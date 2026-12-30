# Unproven

*Build against the coming storm.* A physics-based building game by Proving Grounds.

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
* Godot 4.8 or newer. The Steam edition is found by itself; for another install set the user environment variable `GODOT4_CONSOLE` (the `_console.exe`). VS Code's launch configurations also need `GODOT4` (the Godot exe).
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
**New World** leads to the New World page and to Join (Quick Start comes in a later update). The New World page asks for a name, a seed, the kind of world (War, World War, Peace, Sandbox), the era, progress, size and difficulty. The kind of world is a preset: it sets everything else, and you can change any of it afterwards. **Advanced** reveals the map of the world (click it to open the map editor) and holds the exact size (up to 40,000 km around, the size of the Earth; above 1,000 km a red warning says what that costs), the share of sea, the numbers of main and neutral nations, the length of a day and month, and the travel speeds of ships and aircraft. Era, progress and travel speeds are stored with the world but do not change anything yet. Your settings stay as you left them until you close the game. While a new world loads you choose your nation, one of the main nations or a neutral one, and where to start (for now always at a vehicle editor). Every world is a globe of continents and islands (arcs and archipelagos off the coasts, mountainous chains far out at sea, and countless islets too small for the map): ice at both poles (arctic coasts end in great ice shelves, mostly sheer craggy ice cliffs, cut by winding fjords and crossed by crevasses, with mountains standing up through them; open polar seas fill with icebergs in winter that melt away through summer), rare smoking volcanoes on mountain ranges (mostly in the cold and on islands) whose craters glow at night, deserts mostly on either side of the equator, green in between, rainforest along the equator where it is hottest and wettest, most of all along warm coasts and on tropical islands, with more rain than elsewhere (deserts get less) (tall trees on buttress roots with vines hanging from their crowns, palms, ferns, dark green ground; never beside ice or desert), with forests around the mountains (spruce and snow in the cold; oak, birch, maple and pine further south, turning colour in autumn and bare in winter; cacti and gnarled trees in the desert) and bushes, with climate also depending on height and distance from the sea. World size is the distance around it. The same seed and settings always give the same map. There are no borders: keep going and you come back to where you started. You can walk, swim and fly over all of it: plains, dunes, snow, beaches that slope down to 100 m under the sea, and mountains that end in sheer cliffs at the coast. How far you see is up to you (below). Day and night follow the day length you chose. The sun follows the seasons: high in summer, low in winter, and the other way round in the other half of the world. Weather is local: clouds, rain and storms form, move and fade across the world, so you can see a storm coming, with its rain hanging below it. The wind differs from place to place, dying away for a while in some stretches and blowing harder in others. Storms bring gusting wind that slows you down or pushes you on, higher waves, and lightning that branches toward the highest point near where it strikes and leaves a scorch mark for a few minutes. Strong wind blows sand and snow along the ground. Walking leaves prints in sand and snow (faint ones in grass) that slide a little on slopes and fill in again within a few minutes (sooner in wind), and sprinting kicks up dust behind your feet. The moon goes through its phases once a month. Walking into the wind is slower, with it faster.

**Sound** comes from where things are: face the sea and you hear the waves break as they reach the shore, turn your back and they all but vanish. Bare feet sound different on grass, soil, rock, sand, snow, metal and wood, and louder the faster you go. Wind, rain, thunder (as late as it is far away), rivers, leaves, birds, crickets and volcanoes are heard from where they are, and hardly at all inside a closed vehicle. Hinges and servos whir, heavy duty ones hiss and grind, controls click and hulls clang. Engines rise and fall with their revs and load, and tires rumble and scrape. The vehicle editor is silent. All of it is computed by the game; there is no music yet. The volumes are in Settings → Audio.

**Vehicles** are built at a vehicle editor: a green console with a yellow beacon. A new world begins with you at its screen: look at it and press **LMB**. The editor builds from parts on a 0.2 m grid: blocks, wedges, pyramids, corners, pipes, servos, hinges, knobs, dials, switches, buttons, slider panels, lights and processors. It runs only on your computer, so the same vehicle is at every editor, in any world and on any server. Nothing is saved until you press **Save**; leaving or starting a new vehicle asks first. **Spawn** (Enter) puts it into the world in the marked area beyond the editor (behind its screen): walk in and on it, open doors on hinges, turn knobs and move sliders (**LMB** / **RMB**), flip switches and hold buttons down (**LMB**). Look at it and press **R** in that area to bring it back into the editor, or **Backspace** anywhere to clear it. The map shows every vehicle: click one (**LMB**, on any of its bodies) to send it back to the editor it came from, wherever it is, or to clear it. Vehicles are locked: only you (or the host) can clear yours or take them back, until you unlock one in that same menu. A click on a waypoint removes it or all of them. Knobs, dials, sliders, switches, lights, servos and hinges can be linked with the logic tool (**G**), also through **processors**: small parts that run a program you put together on their own page (double click one with **T**): as tiles on a grid in the **Logic** tab (type a command in words, link tiles, keep commands in its hotbar, keys **1**–**0**) or as code in the **Code** tab (**Ctrl+E** switches). Save them to use again; the **Processors** tab of the parts has presets and the ones you saved. The shape of a ring shows what a value means: round any number, square on or off, half full a fraction from 0 to 1, a triangle a colour (one number RRRGGGBBB, red, green and blue each 0 to 255: 255255255 is white). Dials light up with a backlight in the colour they are given; lights shine in any colour, all round or as a spotlight. Looking at a part in the world shows its name and value. With others in the world, the button with the people in the editor invites them to build along (they need to be at an editor too). While you build together, a small editor chat in the corner is for just you: **Y** types in it, hold **Z** to talk. **Driving:** engine sections, a gearbox, shafts, axles, wheels and a driver's seat make a truck, a transfer case drives all its wheels and suspension arms spring each by itself; parts join where their shafts meet, and the part options (**T**) say what it adds up to and what is missing, set gears, springs and tires, and show the room a wheel needs. Tires grip differently on rock, soil, sand, snow, mud and ice, and in the wet. **LMB** on a seat sits down in it, **F** gets out.

| Keys (defaults) | |
|---|---|
| **WASD** / **Space** / **Shift** | move / jump, swim up / sprint |
| **Ctrl** | crouch (lower, a little slower); in water, hold it and look down to dive (you float at the surface otherwise) |
| **Tab** | first or third person (the third-person camera follows smoothly and doesn't bob) |
| **Mouse** | look (sensitivity, invert Y and FOV in Settings → Gameplay) |
| **RMB** / **Z** | zoom (hold) |
| **LMB** | use what you look at, within arm's reach (a vehicle editor, a door) |
| *In a driver's seat* | **W** throttle, **S** brake, then reverse, **A** / **D** steer, **Space** handbrake, **Left Shift** / **Left Ctrl** shift up / down (where the seat's Gear is linked to a gearbox), **F** get out |
| **R** / **Backspace** | bring the vehicle you look at back into the vehicle editor (from its area) / clear it |
| *In the vehicle editor* | **LMB** place (drag for a line or an area, **Shift** for a box), **Ctrl+LMB** take the part and its colour, **Tab** parts, **1**–**0** hotbar, **J** / **K** / **L** turn the part, **U** / **I** / **O** mirror it; tools: **X** delete, **C** paint, **G** logic, **T** part options, **B** bodies, **V** select (**Ctrl+C** / **Ctrl+X** / **Ctrl+V**, **Backspace**), **R** move, **H** mirror; **RMB** look, **MMB** orbit, **Ctrl**+**MMB** pan, **wheel** dash, **WASD** **E** **Q** fly, **F** focus on build, **Enter** spawn, **Y** / hold **Z** editor chat / talk (building with others), **Ctrl+Z** / **Ctrl+Y** or **Ctrl+Shift+Z** undo / redo, **Ctrl+S** or **F5** save, **F4** key hints, **Esc** exit |
| **Enter** | chat: Local (players within 50 m, also shown over their heads), Global and System tabs; **Tab** changes tab, **Esc** closes |
| **T** (hold) | talk to players within 50 m (voice chat; Settings → Audio) |
| **N** | game settings: environment (weather, time of day), server options (Global chat, names over players) and facts about this world |
| **P** | photo mode (pauses the world): **Space** resume / pause, **WASD** fly, **Q** / **E** down / up, **Shift**, **Ctrl** or both to go faster, **H** panel, hold **RMB** to look while the panel is open, **X** follow the character or fly free, **T** teleport to current location, **mouse wheel** zoom (field of view), **F12** picture. Pictures are saved in `user://pictures` and copied to the clipboard (on Linux this needs `wl-copy` or `xclip`) |
| **F5** | quick save |
| **Esc** | pause (also goes back everywhere); a key of your own can be added |
| **Tab / Shift+Tab**, **Enter** | move through / activate any UI; the mouse works everywhere too |
| **F1** | performance at a glance: frame rate, slowest frame, processor, graphics card, physics, triangles, memory |
| **F2** | performance in full: what each frame's time goes into, stages of the graphics card, triangles, parts of the game, physics, memory |
| **F3** | collider view: only what the physics sees (the light squares of ground that are solid right now, trees, vehicle editors, the character as a cylinder) in plain colours; no plants, sea, clouds, particles or effects. Also a quick way to a higher frame rate |
| **F4** | show / hide the controls help |
| **M** | map of the world, as a globe or flat: right mouse turns or moves it, the wheel zooms; shows you (golden rim), the other players, vehicle editors and vehicles, and coordinates |

Everything except Esc and the menu keys can be changed in Settings → Controls, up to three bindings each, modifiers included.

**How far you see** (Settings → Graphics): *View distance* (10 to 500 km, 120 by default) is for ground and sea as real shapes; past it the planet is a picture on a sphere. *Ground detail* sets how many triangles ground and sea are made of (what you stand on never changes). *Object distance* (100 to 2,000 m, 250 by default) is for grass, stones and other small things, and for waves. *Tree distance* (0.5 to 6 km, 3 by default) is how far you see single trees. *Shadows* (Off, Low, High, Ultra) sets how far they reach. What each *Graphics quality* and *Shadows* level leaves out is in [docs/graphics_settings.md](docs/graphics_settings.md). Every world curves exactly like the Earth, whatever its size, so things sink behind the horizon and mountains stay in sight for as long as they stand above it. Zooming in shows everything in more detail; if that takes a moment, the view blinks black instead of showing things pop in. From space a small world is stretched to fit the planet once.

The night sky is the same on every world: the real stars seen from the Earth, with their colours and brightness, turning once a day. Stare at it for a while.

**Multiplayer** (up to 32, over Steam): open *Multiplayer* in the main menu, the pause menu or the game settings (**N**). *Friends* shows who is online and whose server you can join, *Host a Server* opens the world you are in or a saved one, *Public Servers* lists servers anyone can join, and *Information* shows who is there, how they are doing and who has hosted. No router settings are needed. The world can move to another player's computer while everyone keeps playing: when the host leaves or crashes, or when another computer runs it better. Everyone keeps a copy, but there is only one world: it goes on from whoever hosted last, and an admin can bring back an earlier state. *Set Up a Server* opens a window for a server without the game (`unproven.exe -- --server-setup`). For now all this runs under Valve's test app, so Steam shows "Spacewar": see [docs/steam.md](docs/steam.md). How it works: [docs/multiplayer.md](docs/multiplayer.md).


## Map editor
Click the map on the New World page. **Generate** sets the seed, water, biome shares (arctic, grassland, desert, rainforest), continents and islands. **Paint** has brushes for land, ocean, plains, hills, mountains, smoothing and each biome (grassland, desert, arctic, rainforest), for rivers, lakes and volcanoes (they take shape on the real ground a moment after you draw them; *Remove* takes them away) (`[` `]` brush size, Ctrl+Z / Ctrl+Y undo / redo, wheel zooms, which also brings out smaller rivers and lakes, right or middle drag turns the globe, which stands still while you work on it). The tabs above the map switch between the globe and a flat map; both can be painted. *Blank Map* gives you an empty ocean. **Saved maps** loads, renames and deletes maps you saved with *Save Map*. Maps live in `user://maps/`, one folder each, with all their settings.

## Dev flags
After `--`: `--screenshot=C:/temp/shot.png` saves the screen after a few seconds and quits; add `--goto=settings|about|benchmark|new_world|map_editor|load|play` (`play` starts a throwaway default world) to navigate first. `--default-settings` ignores and never writes your `user://settings.cfg`. In the world: `--storm-now` starts mid-storm, `--pause-now` opens the pause menu, `--smoke-test` runs the automated world check. Example:
```powershell
& $env:GODOT4_CONSOLE --path project --resolution 1600x900 -- --default-settings --goto=about --screenshot=C:/temp/about.png
```

## Docs
* [docs/architecture.md](docs/architecture.md): layering rules, what exists
* [docs/EXTENDING.md](docs/EXTENDING.md): recipes (new C++ node, singleton, scene, input action, setting, rename, version bump)
* [docs/vehicles/](docs/vehicles/README.md): vehicles, building and logic: what exists and how links are named
* [docs/multiplayer.md](docs/multiplayer.md): how a world is shared, what is sent, changing the host, public servers
* [docs/steam.md](docs/steam.md): the Steam test app, an app id of our own, building and uploading
* [docs/graphics_settings.md](docs/graphics_settings.md): what each quality and shadow level leaves out, with measured frame times
* [docs/SETUP_GUIDE.md](docs/SETUP_GUIDE.md): the toolchain setup from the start of the project, and troubleshooting
* [docs/decisions/](docs/decisions/): decision records
* `project/locale/unproven.pot`: every text in the game, for translators (`python tools/extract_text.py` makes it again)

The player-facing name lives in Project Settings → Application → Config → Name; code identifiers use `unproven`, C++ classes the `Unp` prefix, and the namespace is `unp::`.
