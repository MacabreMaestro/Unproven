# Vehicles

From the workbench to the world, and how both stay cheap with many parts.

## Parts and builds (`src/core/building/`)
* Every part is a shape (`parts.cpp`) in one of 24 turns on a grid of 0.2 m cells. A part fills whole cells, so sizes always fit. Its name and description are in `part_catalog.gd`.
* A `Build` is the parts by cell, with colours per side and steps to undo. It reaches 250 cells (50 m) each way from its first block, with at most 200,000 parts. What the editor shows is drawn in chunks of 16 cells, so a change only redraws what is near it.
* **What turns is what is built on a joint.** A part built on the round head of a *pivot* or *rotor* belongs to that joint's body, and so does everything built on it. Everything else is the main body, even parts that touch nothing.

## Files (`vehicle_library.gd`)
`user://builds/<name>.build`: a short line about the vehicle that lists can read alone, then the parts, packed with zstd. Shapes are written by name and cells as differences to the one before, so a van of 986 parts takes 7 kB before packing and new parts can be added at any place in the list. Beside it `thumbnails/` and `backups/` (the last 10, at most one every 10 minutes of building). Files are written next to the old one and swapped in, so a crash never leaves half a vehicle.

## Baking (`UnpBakedVehicle`)
Spawning leaves, for each body:
* **One mesh** with the colours in its corners: no hidden faces, flat areas joined.
* **One compound shape** of as few boxes and convex pieces as it finds (`build_solids.cpp`). Every surface is moved in by a tenth of a cell (2 cm), inside and out: doors clear their frames, and what only touches at an edge is apart. F3 shows these shapes.

| | collides | moves by |
|---|---|---|
| main | yes | the physics |
| pivot | yes, a body of its own | a hinge with a motor, 90° one way, or the other if that is blocked |
| rotor | no, only seen; its weight is on what carries it | an animation |

Measured: 37,480 parts (100 m of ship) bake in 0.5 s on a worker thread into 1,164 shapes; a step of the physics takes 3 ms while it settles and nothing once it sleeps.

## In the world
* `vehicle.gd` is one vehicle, `vehicles.gd` all of them: making, saving with the world, removing (Delete twice), what "use" does.
* **Walking on them.** The character (Jolt's CharacterVirtual) takes over the speed of what it stands on and keeps it when it jumps or steps off; turning turns the view too. Nothing is attached to anything. Both are drawn between the same two physics steps, so they don't shake against each other.
* **In the ground** a vehicle rises to the surface slowly and upright: 5 x 5 places on each side of it are compared with the ground (`PhysicsWorld::raise_buried`).
* **Trees and bushes** in its place are cut for good (`Clearing`), saved with the world.
* Weight is 280 kg/m³ of part. Wind acts at its real strength, not exaggerated as for loose blocks.

## Building together (`shared_build.gd`)
* Whoever the vehicle belongs to invites players who are at a workbench. They only watch until it is unlocked; another vehicle is locked again. Everybody's own vehicle stays as it is.
* Changes travel as steps between those players only (the host of the world passes them on unread). The owner puts them in order; a guest's own step counts for them at once and is put on top again when somebody else's comes in between.
* Each step carries a fingerprint of the whole build (`Build::fingerprint()`, kept up to date with every change). A guest who has something else, or missed a step, asks for the whole build.
* Undo only takes back one's own steps, and leaves alone what others have changed since.
* Cameras are told 15 times a second, shown with a name from 1.2 m away.
* A guest who closes the editor can come back until they leave or are removed. It ends when the owner leaves the world.

## Limits
* 64 vehicles in a world, 60 kB of packed parts for one, 300 kB for all: somebody who joins gets them all at once.
* No engines, wheels or controls yet. Closed hulls aren't watertight and air in them doesn't count: what floats is the material.
* Shared worlds: see [multiplayer.md](multiplayer.md).
