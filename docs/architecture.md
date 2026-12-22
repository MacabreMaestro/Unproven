# Architecture

## Layers
1. **`src/core`**: pure C++17 + Jolt. Never includes `godot_cpp`. All heavy logic lives here: physics, building, world generation, simulation, serialization. Every feature gets a doctest in `tests/`.
2. **`src/gdext`**: thin Godot glue. Nodes and resources wrap the core, convert math types, bind an API for GDScript and sync transforms to rendering. No game rules.
3. **`project/`**: Godot scenes, menus, HUD and flow in typed GDScript. Data (`.tres`) lives in `project/data/`.

## Rules
* `#include <Jolt/Jolt.h>` is the first include in every .cpp that touches Jolt.
* Jolt options are set only through CMake (`CMakeLists.txt`), never with manual `#define JPH_...`.
* Positions are `JPH::RVec3`, 64-bit (`UNP_DOUBLE_PRECISION`), in **world metres** (x, altitude, z) on the unrolled map. The Godot scene is drawn around a movable origin where +y is up; `UnpPhysicsWorld.to_world()` / `from_world()` convert. Save, send and compare world positions only (rotations: `to_world_rotation()`).
* **Up is not +y.** Use `get_upright()`, `get_altitude()`, `get_height_above_ground()`, `put_on_ground()` and `move_over_ground()` instead of `position.y`. When the origin moves, everything gets a `Transform3D` (`origin_shifted`), not an offset.
* Godot's own physics is switched off (`physics_engine = "Dummy"`). Nothing may use its bodies, areas or ray casts.
* Anything another player must see has to follow from the world's map and seed, or from state that can be sent. See [multiplayer.md](multiplayer.md).
* Simulation runs on a fixed tick. Rendering reads or interpolates.
* Bound classes use the `Unp` prefix. Namespaces: `unp::physics`, `unp::building`, `unp::worldgen`, `unp::sim`, `unp::gdext`.
* Anything that must collide with structures (player, vehicles, projectiles) lives in our Jolt world, not Godot's.

## Roadmap → folders
| Project | Done (v0.2) | Next |
|---|---|---|
| Generative world | `worldgen/world_map` (map layers: coast shape, arctic / desert weights, ruggedness; elevation derived), `world_generator` (layers from a seed: continents that may merge, islands, biomes by climate, mountain ranges), `relief` (mountains, cliffs, beaches, enclosed seas), `map_painter` (brushes, undo), `map_picture` (the map on screen, redrawn only where it changed) → `UnpWorldMap`; `worldgen/world_surface` (the ground of the whole world as one function) → `UnpWorldSurface`; `terrain_chunk`, `terrain_streamer`, `scatter` → `UnpTerrainView`; `worldgen/noise` (hash noise, splitmix64 RNG: same seed, same world everywhere); `physics/ground_collision` (solid ground around moving things) | lakes / rivers, tunnels, tracks and footprints |
| Player | `physics/character_controller` (Jolt CharacterVirtual) driven through `UnpPhysicsWorld`; `scenes/world/player.gd` | crouch, a real body |
| Vehicles ([vehicles.md](vehicles.md)) | Parts, builds, undo, meshes and collision shapes in `src/core/building/` (`UnpBuild`, `UnpBakedVehicle`); files and catalog in `scripts/vehicles/`; `scenes/vehicle_editor/`; in the world `vehicles.gd`, `vehicle.gd` | more parts in `parts.cpp` and `part_catalog.gd`, engines, wheels, seats |
| Basic physics | Jolt bodies: boxes with density/friction/restitution, hulls made of many parts, hinges; wind drag (`apply_wind`), impulses | stress and breakage |

## Scene flow
`boot.tscn` → `main_menu.tscn` → Settings / About (fade) · Performance Benchmark (fade → `loading_screen` → benchmark) · New Game / Continue (`Game.start_new_game()` / `continue_game()` store a session → `loading_screen` → `world.tscn`, which reads it with `Game.take_session()`). In game, Esc → pause menu; its Settings opens the normal settings page as an **overlay** (`UiPage.overlay`), so nothing is reloaded.
All navigation goes through `Game` (`change_scene()` = fade + double-transition guard; `load_with_loading_screen()` = the loading screen covers everything until the new scene is really ready).

## UI system
* **Palette** (`scripts/ui/ui_palette.gd`): every UI colour. Presets `storm` (default), `ember`, `high_contrast`. Switch with `UI.set_palette(...)` or the Accessibility tab.
* **Theme** (`scripts/ui/ui_theme_builder.gd`): builds the whole Theme from the palette at runtime (`UI` autoload sets it on the root window). `assets/ui/generated_theme.tres` is only an editor-preview snapshot (`tools/regenerate_theme.ps1`).
* **Scaling**: base resolution 1920×1080, stretch `canvas_items` / `expand`; all sizes are authored in 1080p units. Interface scale (85–130 %) is a setting.
* **Focus**: `UI` autoload handles Tab / Shift+Tab across all visible, enabled controls of the current scene in reading order (top-left → bottom-right), never auto-focuses, and drops focus once a mouse click is *released* (dropping it on press cancels the click: Godot's BaseButton aborts a press when it loses focus) so only hover highlights for mouse users. `UI.push_focus_scope(node)` restricts Tab to a dialog.
* **Settings page**: edits are staged in a draft; **Apply** (greyed out until something changes) commits them, **Close** asks before discarding unapplied changes, **Reset to defaults** (confirm) stages the recommended defaults. Hovering or tabbing onto a setting shows its description in the side panel.
* **Components** (`scripts/ui/components/`): `UiButton` (connect `activated`; `requires_confirmation` → red "Are you sure?"; `trigger()` = click from code), `UiTitleBlock` (auto-fitting two-tone title), `UiTextBlock`, `UiBackground`, `UiPage` (Esc → back; `overlay` mode for pages opened over the game).

## Rendering
`LightingRig` (`scripts/render/lighting_rig.gd`) is dropped into every 3D scene with a preset (MENU / OUTDOOR): AgX tonemapping, procedural sky (palette-derived in the menu, outdoors a day and night cycle with sun, moon and stars: `set_sun()`, with the direction from `SunPath`, which knows the seasons), depth + volumetric fog with sun shafts, soft PCSS sun shadows (reach and quality: `graphics.shadows`), cool fill light, glare (soft-light glow), screen-space reflections, lightning (`flash()`), and weather (`set_storm_level(0..1)` darkens sun and sky). Graphics quality (Low / Medium / High / Ultra, default Ultra) scales SSAO / SSIL / SSR, volumetric fog, MSAA + FXAA/SMAA and mesh LOD (`Settings._apply_render_quality()` + `LightingRig.apply_quality()`).
Materials live in `MaterialLibrary` (`scripts/render/material_library.gd`): the terrain shader (biomes, beaches, rock and snow, flat-shaded triangles) and the water shader (real waves near the camera, depth absorption, whitecaps; a flat plane further out) in `assets/shaders/`. Plants throw their shadows with an instance of their own: the same MultiMesh pressed flat onto the ground away from the sun (`plant_shadow.gdshader`, each pixel darkened once by way of the stencil). That costs far less than the shadow map and never falls on other leaves; stones use the shadow map. Far away plants and stones are simpler meshes of a few triangles, which are as cheap as flat pictures.

## The round world
Every world lies on a sphere with the Earth's radius. The map is the globe cut open into a square "net" (Peirce's quincuncial projection, `worldgen/net.h`): the north pole in the middle, the south pole in the corners. Angles are kept, and copies of the square, every other one upside down, fit together without a seam in all directions. So the ground is one endless flat function, and a world smaller than the Earth repeats as you go around it. `Chart` (`common/planet.h`) wraps that plane around the sphere near the origin, and gravity points to the planet's centre (`physics/frame.h`).

The price of any flat map of a globe: scale changes across it (the game measures distances on the net, so land near one of four points on the equator is larger to walk across than the globe in the map editor suggests). At those four points the net turns; generated maps keep them in the sea.

Seen from far above, the map is drawn on the globe once, whatever the world's size (`WorldView._grow_map`, shader globals `world_globe` / `world_globe_turn`). Only the picture changes. On the ground and up to 150 km, the curve is the Earth's. From there to 1000 km the map grows by a factor of up to (Earth / world size), and from 700 to 2000 km the flat picture bends onto the sphere (`net_direction` in `world_common.gdshaderinc`). The sun, the sky, flight and orbits all go on as on a 40,000 km world that repeats the map: flying off one edge brings you back on at the other, and you land wherever you aimed. In orbit over a small world the globe below turns (Earth / world size) times faster than an Earth orbit would suggest.

## Game world (`scenes/world/`)
| Node / script | Role |
|---|---|
| `world.gd` | Loads the slot's map + config, builds the ground, keeps the clock, spawns, wires systems, save/load (`collect_state()` / `restore()`), `--smoke-test` |
| `UnpPhysicsWorld` | The Jolt world: ground, sea, loose and fixed bodies, player character; converts between world and scene positions; steps after game logic (priority 100) |
| `world_view.gd` | What the current camera sees: ground and scatter (`UnpTerrainView`), sea, clouds, the planet from afar, haze, view distances, zoom, origin shifts |
| `cloud_layer.gd` | 3D clouds, storm towers and distant rain, drawn at a fraction of the screen size into two buffers in turn, each frame blended with the last (reprojected, jittered), so they stay smooth and steady in flight; flat beyond 60 km, and on the globe from space |
| `photo_mode.gd` | Free camera, photo panel, filters, pictures |
| `player.gd` | First-person controller over the C++ character; camera interpolated between physics ticks |
| `workbenches.gd` | Where vehicles are built: green cubes, saved with the world; a new one gets one in front of the character |
| `reach.gd` | What the character can use: solid things within 1.6 m of their chest that were registered with `Reach.add()` |
| `scenes/vehicle_editor/vehicle_editor.gd` | `VehicleEditor`: tools and files; covers the world (which isn't drawn meanwhile). `EditorStage` draws, `EditorCamera` moves, `VehicleEditorUi` has the buttons. Purely local until `spawn()` |
| `shared_build.gd` | Building one vehicle together, between the editors of the players who do |
| `vehicles.gd`, `vehicle.gd` | The vehicles in this world: making, using, removing, saving, keeping them the same for everyone |
| `weather.gd` | The world's weather around player and camera, what the player has set by hand (it forms around them only), wind and waves (C++ forces on all bodies), lightning strikes |
| `world_map.gd` | The map (M): globe or flat (MapView), an arrow per player in their colour (`Net.color_of`), pins for workbenches, coordinates |
| `game_settings.gd` | The panel with this world's settings (N): environment (weather, time of day), facts |
| `weather_effects.gd` | Near the camera: rain and blowing dust or snow in a box that moves with the camera (world-space motion, fine layer close by for density), spray, wet terrain, plants in the wind |
| `lightning.gd` | Draws strikes from `Weather.strikes` (from storm clouds, also without rain; the last leap goes to the tallest thing within 90 m). Each has a size from its seed: a straight bolt or a branching tree, broken up to about 1 m (worked out on a thread), and a crater, sparks and smoke to match. The scorch mark fades in 5 minutes |
| `tracks.gd` | Footprints and slide marks in sand and snow: a depth map around the camera that the terrain shader shades as dents, filled in faster the windier it is (100 minutes in still air). Prints press in over 0.3 s. Every print is also noted, so a trail is there again when one comes back. Puffs have the ground's colour (`WorldView.ground_color`). Visual only |
| `scripts/game/camera_zoom.gd` | `CameraZoom`: smooth zoom for any camera (player, later camera parts and screens) |
| `scripts/render/moon_surface.gd` | `MoonSurface`: the moon's cratered texture, generated once |
| `hud.gd`, `pause_menu.gd` | HUD (controls help, what can be used, toasts) and the pause overlay |
| `scripts/game/` | `WorldConfig` (game-mode presets, linked day/month/size scaling, seed parsing), `SaveSystem` (one folder per world: versioned JSON + compressed map, atomic writes) |

### The ground
The ground behaves as one mesh of triangles `kGroundCell` (4 m) wide for the whole map (`common/ground_source.h`), large enough to read as facets, but a 400 km world would need 20 billion of them. So nothing stores it: `WorldSurface` computes the height at any point from the map layers and seed, always the same on every machine, and everything is built from it on demand.

* **Seen:** `TerrainStreamer` keeps a quadtree of square tiles around the camera, built on worker threads. The ground's finest level has the 4 m triangles (the waves of the sea go down to 1 m); each level doubles the size and reaches twice as far. Every vertex also carries its height in the next level, and the shader slides toward it with distance, so levels change without a jump and neighbours meet exactly. Rock uses 8 m triangles for a more jagged face. Each triangle has one colour, looked up at its middle (`terrain.gdshader`); footprints are drawn on top as fine as ever. Only tiles that clear the horizon are built (`common/planet.h`, Earth's radius), and those behind the camera get less detail. The sea uses the same tree, skips places under land, and is a plain surface further out (`water_far.gdshader`). From 50 km up mountains sink away and the ground blends into the map's picture (`net_picture.gdshaderinc`), which `globe.gdshader` shows on the whole planet from 130 km on, in exactly the same places, so any continent one sees can be flown down to.
* **Loading** never holds up a frame: everything is built on worker threads and put into the scene a piece at a time within `WorldView.work_ms`, which shrinks when frames come late. Plants, stones and trees of a new piece come up one after another; old pieces are freed a few at a time. Never give a filled MultiMesh another mesh: Godot reads it back from the graphics card, which stops everything for milliseconds (`UnpTerrainView::change_meshes`).
* **Solid:** `GroundCollision` makes 16 m collision tiles (32 triangles) under moving bodies and players, and ahead of them along the way they move (0.3 s: the faster, the further; nothing to the sides or behind), and drops them a second after nothing needs them. Trees, workbenches, cave roofs and icebergs are solid by the same rule (`UnpPhysicsWorld.get_paths`, `get_distance_to_paths`). Bodies more than 300 m from the player stand still until somebody comes (`PhysicsWorld::set_watchers`). In multiplayer each machine does this around its own player. Nothing exists below: whatever gets under the surface rises back out (`PhysicsWorld::raise_buried`). Tunnels will have to change those two places.
* **Multiplayer:** `SteamService` and `SteamPeer` (Steam), `Net` (the session) and `SharedWorld` (what is said about the world), see [multiplayer.md](multiplayer.md).
* **Forests:** `forest.h` places trees and bushes in 32 m blocks from the seed; `ForestStreamer` grows them in 256 m cells on worker threads and `UnpForestView` draws them (models close up, pictures of the same models further away). `TreeMeshes` grows the models from flat polygons, several of each kind (`kTreeVariants`, eight shapes of cactus), `Forests` renders the pictures at the first start of a world, follows the season (one shader global, `world_season`, that grass and ground follow too: leaves turn and then fall at a steady rate through autumn, leaf by leaf close up) and makes boxes for the trees near anything that moves. Deserts have cacti only, and palms at an oasis. Close up, crowns show single leaves (`MaterialLibrary.leaf_texture`); far away two pictures hold a tree's colours and the directions its faces look, so sun, dusk and moonlight fall on it as on the model. Wind is one wave function shared by all plants (`plant.gdshaderinc`), so swaying costs no CPU time: trunks sway a little, branches swing as a whole, leaves quiver, and beyond 400 m everything stands still.
* **Rivers and lakes:** `Waters` (`waters.h`) is worked out once per world, from the real ground (the lowest of a few places in every map pixel), on land of 500 km² and more. Water fills hollows up to their way out; the deep ones are lakes, with the hollow's own shore. Rivers run where enough land drains through, so their size follows from the continent; from about 10 m across to 40 m at most, whatever the continent (`half_width()`). Every river comes from a lake or from hills, never out of a plain, and begins with a few rivulets. The exact way of a river is found when something first needs it (`course()`, any thread): over the lowest ground, winding on plains, never uphill, never cutting deeper than about 14 m. The land comes down to a river as a whole, then bed and banks are shaped (`carve`). Where the land breaks off, the river falls (`Course::Fall`, spray and mist: `Waterfalls`); on flat coasts it opens like a funnel, sometimes with an arm to either side (`add_arms()`), and its surface fades into the sea's.
* **One kind of water:** whatever floats, swims, wades or looks at water asks `PhysicsWorld::water_at()` (`UnpPhysicsWorld.get_water()`): its level, its flow, and whether it is sea, lake or river. Nothing else decides how characters and bodies behave in it; only the surfaces are drawn differently (`water.gdshader`, `inland_water.gdshader`).
* **Drawn by hand:** `WorldMap::features` marks pixels as river, lake, volcano or bare. A drawn river is a line of lower ground to `Waters`, so water follows it and the land's own dips; it may cut deeper, cross deserts and small islands. A drawn lake is dug first (`Basins`), its shore following the contours, then filled; natural rivers that would drain it give way. A drawn volcano takes its size from its area.
* **Sea floor:** `sea_floor.h`. `sea_floor(distance from the coast)`: beach, shelf (140 m), slope and a plain near 4000 m, at the same rate on every world, so small worlds have shallow seas. `SeaFloor` adds hills, terraces, canyons, gullies, boulders, trenches (only more than 90 km out) and reefs with a cave through them. The ground has one height per place, so a cave's roof is a body of its own (`SeaCaves`: drawn and solid only nearby). Light fades with depth (`world_under`). `world_warmth` makes the sea clearer and bluer in warm parts.
* **Small things:** `ScatterStreamer` places grass, stones, shrubs and, on the floor of seas and lakes, seagrass and weeds (`seaweed.gdshader`) in 32 m cells from the seed, all around close by and further away only in and just outside the view. Doors, people and the like should use the same distances (`WorldView.object_distance()`).
* **Shaders:** `assets/shaders/world_common.gdshaderinc` bends the world and adds the haze. Any shader for things that can be far away must use it; standard materials get matching fog from the environment.

## What exists today (v0.1.51)
| Piece | File(s) | Role |
|---|---|---|
| `UI` autoload | `project/autoload/ui.gd` | Palette + generated theme, Tab focus navigation, click-focus release, minimum window size |
| `Settings` autoload | `project/autoload/settings.gd` | `user://settings.cfg` load/save/apply (display, frame-rate limit, graphics quality, audio buses, gameplay, palette, UI scale, debug overlay). `--default-settings` = ephemeral |
| `SteamService` autoload | `project/autoload/steam_service.gd` | Steam: signing in, lobby, friends, invitations. Never started headless |
| `Net` autoload | `project/autoload/net.gd` | Multiplayer session: hosting, joining, who is there, changing the host |
| `Game` autoload | `project/autoload/game.gd` | State machine, fades, loading-screen flow, new game / continue sessions, pause (Esc), F3 overlay, `--screenshot=` / `--goto=` dev flags |
| `GameInfo` | `project/scripts/core/game_info.gd` | Title, tagline, studio, versions (game, core, Jolt, Godot) |
| `InputActions` | `project/scripts/core/input_actions.gd` | Every control: default bindings, rebinding, reading input |
| UI template | `project/scripts/ui/` | Palette, theme builder, components (see UI system) |
| `LightingRig` | `project/scripts/render/lighting_rig.gd` | Shared quality-aware lighting / environment |
| `Spinner` | `project/scripts/components/spinner.gd` | Spin/bob component (menu cube) |
| Menus | `project/scenes/menus/` | Main menu, New World (presets, linked day/month/size, map preview, seed, start location), Map Editor (generate, paint, saved maps; all work on the map runs on a worker, and `MapDetails` finds the real rivers, lakes and volcanoes in the background for one mesh that `map_details.gdshader` lays over globe or flat map), Load World (saved worlds: play / rename / delete), Settings (General, Audio, Graphics, Controls, Gameplay, Accessibility), About |
| World setup | `project/scripts/game/` | `WorldConfig` (rules for a world's settings), `WorldDraft` (the world being set up, kept in `Game` for the session), `MapGenerator` (generates its map on a worker thread), `SaveSystem` (worlds), `MapLibrary` (saved maps), `MapFile` (map.bin / map.png), `Storage` (safe file writes) |
| Loading screen | `project/scenes/loading/` | `LoadingScreen`, made by `Game.load_with_loading_screen()`: spinning ring, a block per 5 %, percentage, what is being worked on. Each step counts for the time it took here last (`user://loading_times.json`). `WorldLoading` (`scripts/game/`) does on a worker whatever can be: save, map, ground, pictures, noise. The world scene then sets itself up over several frames, and tells how far it is (`report_loading()`); `is_loaded()` ends it |
| Performance Benchmark | `project/scenes/benchmark/` | 1000 Jolt cubes, MultiMesh rendering synced by C++ (`sync_multimesh`), HUD, `--smoke-test` |
| UI self test | `project/scenes/tests/ui_self_test.*` | Headless checks of focus order, Tab/Enter, mouse clicks, confirm buttons, palette swap, settings draft / Apply / Reset |
| Game world | `project/scenes/world/` | See "Game world" above; world smoke test walks, uses the workbench, storms, saves/reloads, pauses |
| `UnpWorldMap` (C++ resource) | `src/gdext/resources/unp_world_map.*` | World-map generation from a settings dictionary (thread-safe), painting with undo, elevation / biome / land queries, start-point search, map image, `pack()` / `unpack()` for saves |
| `UnpWorldSurface` (C++ resource) | `src/gdext/resources/unp_world_surface.*` | The ground of a world map: height and materials anywhere |
| `UnpWeather` (C++ resource) | `src/gdext/resources/unp_weather.*` | The weather anywhere at any time: a pure function of map, seed and moment (clock, time of day, the weather players have set around them) |
| `UnpTerrainView` (C++ node) | `src/gdext/nodes/unp_terrain_view.*` | Draws ground and scatter around a camera |
| `UnpInfo` (C++ singleton) | `src/gdext/singletons/unp_info.*` | Core/Jolt version, build type, precision |
| `UnpPhysicsWorld` (C++ node) | `src/gdext/nodes/unp_physics_world.*` | Owns a Jolt world, steps on physics tick, bulk MultiMesh sync, blocks with materials, ground and sea, raycasts, wind, impulses, characters |
| CI | `.github/workflows/ci.yml` | Windows build + unit tests + headless benchmark, UI and world tests on push/PR |

See `docs/EXTENDING.md` for step-by-step recipes.

## Decisions
Record each significant decision as `docs/decisions/NNNN-title.md`.
