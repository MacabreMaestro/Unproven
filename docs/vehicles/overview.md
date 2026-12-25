# Vehicles

From the vehicle editor to the world, and how both stay cheap with many parts. What comes next: [roadmap.md](roadmap.md).

## Parts and builds (`src/core/building/`)
* Every part is a shape (`parts.cpp`) in one of 24 turns on a grid of 0.2 m cells. A part fills whole cells, so sizes always fit. Its name and description are in `part_catalog.gd`.
* A `Build` is the parts by cell, with colours per side and steps to undo. It reaches 250 cells (50 m) each way from its first block, with at most 200,000 parts. What the editor shows is drawn in chunks of 16 cells, so a change only redraws what is near it.
* **What turns is what is built on a joint.** A part built on the head of a *servo* or the top of a *hinge* belongs to that joint's body, and so does everything built on it. Everything else is the main body, even parts that touch nothing. The Bodies tool (B) shows each body in its own colour.
* **Joints.** A servo turns about the middle of its head; the large servo's hole takes the head's colour. A small hinge swings about its pin, each side plate with its own colour. The large hinge (3x3) swings about the middle of its middle cell, its base in whole cells (since 0.1.56: large hinges in older vehicles sit half a cell differently).
* **Primary and secondary bodies.** A new body is secondary: it has no collision shape at all (none is computed), so it touches nothing, not even the ground, and doesn't show in F3; it only turns on its joint, with its weight. Rays find it all the same, in GDScript (`Vehicle.cast_ghosts`), so its knobs and switches can be used. A primary one collides with everything and shows in F3. A servo or hinge on a primary body is stopped by what it would hit.
* **Every joint turns a body of its own.** The Bodies tool merges two bodies unless one hangs on a joint of the other (a joint's head and base can't be one body) or joints join them already (then one body would hang on two joints). A merged body is primary or secondary as the body chosen first was.
* **Settings and links** (`VehicleDesign.settings`, `links`): speed, strength, ranges and steps of parts (Part options, T), and which output drives which input (Logic, G). They are saved with the vehicle. How power, ropes and chains would join them: [connections.md](connections.md).
* **Logic (G).** Every part with logic has a name plate: its inputs on the left, its outputs on the right, grey where it has none. Under the mouse every plate unfolds the list of its ports (click the name to keep it open). Drag from an output to an input; drag a linked input to move or drop its link; **Ctrl+click** a ring to unlink it. What each part takes and gives is in `logic_ports.gd` (`LogicPorts`).
* **Port kinds.** Every wire carries one number; a port's kind says what it means and how it is drawn. An input is a ring, an output the smaller shape alone; links are drawn in the colour of what they carry, and a linked input is filled with it.

| Kind | Input / output | Colour | Read as |
|---|---|---|---|
| Number | round ring / circle | light grey | the number as it is |
| Switch | square ring / square | orange | on above 0.5 |
| Fraction | half-full ring / half circle | violet | 0 to 1 |
| Colour | triangle ring / triangle | teal | one number RRRGGGBBB, red, green and blue each 0 to 255: 255000000 red, 255 blue, 255255255 white, 0 off (`rgb(r, g, b)`, `red(c)`, `green(c)`, `blue(c)` in code) |

  Any output goes to any input. A link between kinds that don't go together (a colour as anything else, anything else as a colour, a fraction as a switch) gets a small sign at its input, and its tip says why. Numbers go anywhere: processors give numbers. Kept for later: yellow for electricity, blue for fluids, green for shafts.
* **Keys of links** (`LogicKeys`): `"x,y,z"` for a part's first input or output, `"x,y,z/in/N"` for a processor's inputs (numbered from 1, without gaps), `"x,y,z/in/Name"` for another input of a part (`/in/Light`, `/in/On`, `/in/Slider 2`) and `"x,y,z/out/Name"` for the outputs a processor's code names or another output of a part (`/out/Slider 2`).
* **Processors.** A part (1x1, 1x2 or 2x2: only the look differs) that runs a small program every frame (`UnpProgram`, C++). Tune (T) shows its inputs and outputs; a double click or *Edit Processor* opens its page: Overview, Logic (the program as tiles on a grid, [logic_view.md](logic_view.md)) and Code, a small code editor with help and examples. Ctrl+E switches between Logic and Code; both show the same program. Leaving it with changes asks: *Save*, *Exit Without Saving* (the changes stay on the part) or *Cancel*.
* **Saved processors** (`ProcessorLibrary`, `user://processors/<name>.json`: name, code, size, inputs). *Save* and *Load* open one page (`ProcessorLibraryPage`): every saved processor, newest first, with a picture of its top, its size, inputs and outputs, and a search. Loading: click one. Saving: click one to save over it, *Save* to save over the one of the processor's name, or a new name and *Save as New*. Loading a larger one asks first, then makes the part that large (parts where it grows are removed); a smaller one only gives its program and inputs. The parts' *Processors* tab has the blank processor, the presets (Add, Sub, Mult, Pick, Scale, Smooth, Blinker, Light Test, Colour) and the saved ones: choosing one places processors with its program until another part is chosen. Files saved before 0.1.62 load onto any size, with inputs named after what is linked.
* **A processor's inputs.** A new processor's are named after what is linked to them, and linking to its last ring adds one. Once its code is changed on its page, or it is loaded or placed from the saved ones, its inputs are its own (setting `inputs`): that many, named so whatever is linked, kept when it is saved, shown in the logic tool before anything is linked. On the Overview they are added, named, described (the description shows in the logic tool), moved and deleted; renaming one renames `input("Name")` in its code. *Name After Linked Parts* goes back. Language: `let` / `keep` variables, `if` / `else if` / `else`, `while`, `break`, `+ - * / % ^`, comparisons, `and or not`, `input("Name")` or `input(1)`, `output("Name", value)` and 30 functions (trigonometry in degrees; `choose(condition, a, b)` picks a value). At most 20,000 steps a run, 64 inputs and 32 outputs. Processors run in order of what they take from each other. Their top is flat and blank until they are named, then shows the name in letters of one size for each size: 4 letters on a 1x1, 8 along a 1x2, two rows of 8 on a 2x2. A small black pin at the bottom of their sides for each input linked, four to each side of a block (so 32 on a 2x2). Outputs have no pins. The overview lists each input as *Name (Part, Port, range)*, for example *Throttle (Knob, Value, 0 to 100)*.
* **Controls.** A *knob* is turned with LMB / RMB between its lowest and highest, and has marks at both ends. A *dial* shows a value with its pointer. A *switch* is flipped with Use (LMB): 0 or 1, or with *Three positions* 0, 1, 2 and back; *Position at spawn* sets where it starts. Its input *Set* (Switch; a Number with three positions) moves it when what it is given changes: on above 0.5, with three positions to the nearest. A *button* is pressed with Use. As a push button it gives 1 for as long as Use is held, 0 once it is let go (or the player opens a menu or photo mode); its input *Press* (Switch) holds it down while it is on, as if a player held it, and it always starts up, even in a vehicle saved while it was held. With *Toggle* each press turns it on or off, and its input *Set* (Switch) turns it on or off when what it is given changes, as a switch's does. The rule for every control: an input called *Set* moves it when what it is given changes, one called *Press* holds it while it is on. In the world, what moves on a control (a switch's rocker, a button's cap, a knob, a slider, a dial's pointer) goes smoothly to its new place in about a tenth of a second; what it gives changes at once. A *slider panel* has one to three sliders, square knobs in dark tracks, moved like a knob (aim anywhere on the panel: the nearest slider across it moves); each has its own name, lowest, highest and start. Their values are kept with the vehicle and told to everyone, like a knob's.
* **Set inputs.** A knob's first input and each slider's (Fraction) move it when what they are given changes: 0 to its lowest, 1 to its highest, as if a player moved it; in between, players can still move it. What they are given at spawn only counts once it changes.
* **Backlights.** Dials have a second input, *Backlight* (Colour): the face behind their marks and pointer lights up in that colour. Not linked, or 0, it is dark. Knobs, switches and sliders don't glow.
* **Lights.** A bulb sunk into a block. Input *Colour* (dark while not linked or 0), input *On* (Switch; not linked: always on). Options: brightness, reach, spotlight and its width. No shadows, and they fade beyond 90 m.
* **How they look.** `ControlLook` puts together what a logic part shows besides its shape, the same in the editor (as at spawn), its part pictures and the world: meshes from `PartVisuals`, all inside the part's cell; black marks by `control_marks.gdshader`; what glows (a dial's face, a bulb) by `control_glow.gdshader`; a light's `OmniLight3D` or `SpotLight3D`; a processor's pins and its name (`Label3D`). The editor and its pictures draw them without lights, as they draw parts (`control_flat.gdshader`, `control_marks_flat.gdshader`). The pictures of parts in the inventory and hotbar are in the paint chosen.
* **Part options (Tune, T)** are laid out the same for every part: what it is, its name, its inputs and outputs (with the marks of their kinds), then its options (a slider panel's for each slider). They scroll when they would reach the key hints.
* **Names and tips.** Knobs, dials, switches, buttons, lights and processors have names (Tune), and sliders each their own. In the world, looking at a part shows its name and value under the crosshair (Settings, Accessibility, Part tips).

## Files (`vehicle_library.gd`)
`user://builds/<name>.build`: written only when the player saves. What is in the editor is kept apart in `user://builds/editor`. A short line about the vehicle that lists can read alone, then the parts, packed with zstd. Shapes are written by name and cells as differences to the one before, so a van of 986 parts takes 7 kB before packing and new parts can be added at any place in the list. Beside it `thumbnails/` and `backups/` (the last 10, at most one every 10 minutes of building). Files are written next to the old one and swapped in, so a crash never leaves half a vehicle. Since 0.1.56 the parts are format 4: a part with several colours writes how many it has, so a shape that gains a colour later (the small hinge's second side plate, the large servo's hole) still reads older files, the new colour taken from the one it was split from.

## Baking (`UnpBakedVehicle`)
Spawning leaves, for each body:
* (The last 8 baked are kept while the world is open, by their parts: the same vehicle again spawns at once without the loading screen, and changing settings or links bakes nothing.)
* **One mesh** with the colours in its corners: no hidden faces, flat areas joined.
* **One compound shape** of as few boxes and convex pieces as it finds (`build_solids.cpp`). Every surface is moved in by a tenth of a cell (2 cm), inside and out: doors clear their frames, and what only touches at an edge is apart. F3 shows these shapes.

| | collides | moves by |
|---|---|---|
| main | yes | the physics |
| on a servo | the ground, or everything if primary | a motor to the angle its input asks for (degrees, more than one turn), or at a speed with free spin |
| on a hinge | the ground, or everything if primary | a motor between -90° and 90° (bent: 0° to 180°) |

Small servos and hinges are half as strong as the 3x3 ones.

Measured: 37,480 parts (100 m of ship) bake in 0.5 s on a worker thread into 1,164 shapes; a step of the physics takes 3 ms while it settles and nothing once it sleeps.

## In the world
* `vehicle.gd` is one vehicle, `vehicles.gd` all of them: making, saving with the world, clearing (Backspace) or bringing back into the editor (R, from its area; from the map, from anywhere, to the editor it was spawned from), locks (only the owner, or the host, may clear or take back a locked vehicle), what "use" does, knobs turned with the left and right mouse buttons.
* **Walking on them.** The character (Jolt's CharacterVirtual) takes over the speed of what it stands on and keeps it when it jumps or steps off; turning turns the view too. Nothing is attached to anything. Both are drawn between the same two physics steps, so they don't shake against each other.
* **In the ground** a vehicle rises to the surface slowly and upright: 5 x 5 places on each side of it are compared with the ground (`PhysicsWorld::raise_buried`).
* **Trees and bushes** in its place are cut for good (`Clearing`), saved with the world.
* Weight is 280 kg/m³ of part. Wind acts at its real strength, not exaggerated as for loose blocks.

## Building together (`shared_build.gd`)
* Whoever the vehicle belongs to invites players who are at a vehicle editor. They only watch until it is unlocked; another vehicle is locked again. Everybody's own vehicle stays as it is.
* Changes travel as steps between those players only (the host of the world passes them on unread). The owner puts them in order; a guest's own step counts for them at once and is put on top again when somebody else's comes in between.
* Each step carries a fingerprint of the whole build (`Build::fingerprint()`, kept up to date with every change). A guest who has something else, or missed a step, asks for the whole build.
* Part options and logic links go the same way, but lighter: a guest sends each change, and the owner tells everyone all options and links at most 10 times a second.
* Undo only takes back one's own steps, and leaves alone what others have changed since.
* Cameras are told 15 times a second, shown with a name from 1.2 m away.
* A guest who closes the editor can come back until they leave or are removed. It ends when the owner leaves the world.
* While at least two build together, they have a chat and a voice channel of their own, apart from the world's (`editor_chat.gd`, SharedWorld Kind.BUILD_TALK): Y types, Z held talks; only they see and hear it, wherever they are.

## Limits
* 64 vehicles in a world, 60 kB of packed parts for one, 300 kB for all: somebody who joins gets them all at once.
* No engines, wheels or seats yet (see [roadmap.md](roadmap.md)). Closed hulls aren't watertight and air in them doesn't count: what floats is the material, and every part weighs 280 kg/m³.
* Shared worlds: see [multiplayer.md](../multiplayer.md).
