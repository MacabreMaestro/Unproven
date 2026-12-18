# Multiplayer

Up to 8 players in one world. One opens it (Pause menu → Multiplayer → *Open to Other Players*), the others join from the main menu (*Join World*) with the host's address and port. The host can make someone else the host while playing, and if the host disappears another player's computer takes over.

## Who does what
| Code | Job |
|---|---|
| `autoload/net.gd` (`Net`) | the session: connecting, who is there, versions, changing the host. Carries messages, knows nothing about the world |
| `scenes/world/shared_world.gd` (`SharedWorld`) | what is said about the world, and checking what is received |
| `scenes/world/other_player.gd` (`OtherPlayer`) | another player as they are shown here |
| `scenes/world/players_panel.gd`, `scenes/menus/join_page.gd` | the two pages |

Everyone is connected to the host only (ENet, UDP port 24870 unless changed, compressed). The host checks what guests send and passes it on.

**Each machine moves its own player.** So there is no delay on your own controls. The others are shown 0.14 s late, which is what makes them move smoothly. Players don't bump into each other.

**Blocks are simulated on every machine**, and the machine of the player nearest to a block has the say about it: ten times a second it tells where its moving blocks are, and exactly where they came to rest. The others follow. Physics is never run in lockstep (Jolt is deterministic only under conditions we don't want to depend on). Players can be any distance apart, since nobody has to simulate what is far away.

## What follows from the world alone (nothing is sent)
* **Map, ground, small things, islets, ice shelves, fjords, crevasses:** from the map and its seed. A player who joins gets the map (a few hundred kB) once.
* **Forests and bushes:** every tree from the seed and the place (`forest.h`). Each machine makes a box only for the trees near what moves on it. Season and colours follow from the date; how leaves sway and bushes bend is each machine's own.
* **Rivers and lakes:** from the map and the seed; the flow from the place, arctic ones from the date.
* **Volcanoes, smoke, icebergs, moon, stars, clouds:** from the seed, the place, the clock and the weather settings.
* **Weather, wind and waves:** a function of the seed, the clock and the weather settings.
* **Footprints and scrapes:** each machine draws them for the players and blocks it shows.

## What is sent
| What | How often | Size |
|---|---|---|
| Where a player is and looks | 15 times a second while it changes, else once a second | 25 bytes |
| Moving blocks | 10 times a second, at most 32 at a time; only those that moved 1 cm | 36 bytes each |
| Blocks that came to rest | once | 41 bytes each |
| Placing / removing a block | once | 41 / 4 bytes |
| Weather settings | when the host changes them | about 200 bytes |
| The clock | every 5 s | about 30 bytes |
| Lightning (made near each player, once for players close together) | per strike | 28 bytes |

Players more than 3 km apart hear of each other's movements once a second. Measured: a host sends 0.7 kB/s to two guests while one of them walks.

## Changing the host
* **Planned** (`Net.hand_over()`): the new host opens its port first. Only if that works is everyone told to go there. The game goes on meanwhile; changes made in those moments are sent again to the new host.
* **The host quits:** the same, to the first player who can.
* **The host crashes or loses its connection:** everyone notices within about 10 seconds and knows the same order (who joined first). The first one still there takes over and the others connect to them.
* Nobody loads anything again: every machine already has the whole world. The new host saves it as a world of its own.

**What it needs:** the new host must be reachable by the others. In one home network that is the case (Windows asks once whether the game may use the network). Over the internet the new host's router must forward the port as well; if nobody can be reached, everyone plays on alone in their own copy and is told so. There is no relay or matchmaking server.

## Rules
* Send **places** (`to_world()`, `get_body_place()`), never scene positions: every machine has its own origin. A place may come from another copy of the map; `frame_at()` and `set_body_place()` take the nearest.
* A block is known by its number (`BlockStore.number_of()`), the same everywhere. Body ids are one machine's own.
* `BlockStore.place()` and `remove()` are the only ways to change what is built; the others hear of it by themselves.
* Game rules must not read the camera, view settings or photo mode.
* Randomness that affects the game comes from the seed or is decided on one machine and sent.
* Check everything that is received: size, range, finite numbers. Objects are never decoded.
* All players need the same version of the game.

## Not there (yet)
* Passwords, kicking, permissions: anyone who can reach the port can join and build, and players learn each other's addresses. Play with people you trust.
* Chat, and names or colours to choose beyond the name.
* Players bumping into each other.

## Test
`res://scenes/tests/net_self_test.tscn` starts three copies of the game on this computer that build, walk, hand over, and lose their host (part of `tools/run_tests.ps1`).
