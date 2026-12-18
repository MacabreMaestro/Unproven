# Multiplayer: what is ready and what is missing

There is no networking yet. This is how the game is built so that it can be added, and what to keep to.

## The plan
One machine (the host or a server) runs the physics. The others send their input and show the state they receive. Physics is not run in lockstep: Jolt is deterministic only under conditions we don't want to depend on.

## What follows from the world alone (nothing to send)
* **Map, ground, small things:** computed from the map and its seed. A player joining needs the save's `map.bin` (a few hundred kB) and `world.json`, or just the settings for an unpainted map.
* **Clouds:** the world's seed, its clock and the weather (`cloud_layer.gd`).
* **Islets, ice shelves, fjords, crevasses:** part of the ground (`WorldSurface`), from the map and seed.
* **Volcanoes:** shape from the map and seed (`WorldSurface`); smoke and glow from that and the weather (`Volcanoes`, `SmokePlume`).
* **Icebergs:** from the seed, the place and the date (`IcebergField`); their colliders are fixed boxes each machine adds near its own player. Nothing about them is sent.
* **Forests and bushes:** every tree, its kind and size, from the seed and the place (`forest.h`). Each machine makes a box only for the trees near what moves on it (`Forests`). Season and colours follow from the date, sway is each machine's own.
* **What is drawn:** every machine streams tiles for its own camera (`WorldView`).
* **Moon and its phase:** from `World.day` and `time_of_day` (`SunPath.moon_phase()`).
* **Bolts, sparks and scorch marks:** drawn by `Lightning` from the strike records alone.
* **Footprints and scrapes:** local only (`Tracks`), each machine draws them for the characters and blocks it shows. They don't affect the ground's shape or collision.
* **Weather, wind and waves:** a function of the world's seed, its clock and the weather settings (`Weather.serialize()`). The same on every machine, different from place to place.

## What has to be sent
| What | Where it is now |
|---|---|
| Player input: a velocity and four buttons per tick (jump, rise, crouch, dive) | `Player._physics_process` → `UnpPhysicsWorld.set_character_input()` |
| Footprints of other players | `Tracks.put_foot()` takes one print; feed it from their positions, or send nothing and walk the same model for them |
| Player positions and where they look | `get_character_position()`, yaw, pitch |
| Placing and removing blocks | `BlockStore.place()` / `remove()` are the only two ways |
| Moving bodies (sleeping ones don't change) | `get_body_transform()` |
| Weather settings (the host's, when they change), clock | `Weather.serialize()`, `World.day` and `time_of_day` |
| Lightning strikes: where, when and a seed for the shape of the bolt (the host picks them) | `Weather.strike()` makes one, `Weather.add_strike()` takes one; recent ones are in `Weather.strikes` and saved |

## Rules
* Send **world** positions and rotations (`to_world()`, `to_world_rotation()`): every machine has its own scene origin.
* Game rules must not read the camera, view settings, or photo mode. Those are local.
* Randomness that affects the game comes from the world's seed or is decided by the host.
* Collision with the ground already works around any number of players and bodies.

## Still to do
* Network ids for blocks: body ids belong to one machine's physics world. `BlockStore` should map ids when this starts.
* Pausing: a shared world can't stop because one player opened the menu.
* Undo per player, permissions, joining and leaving, prediction for the own character.
