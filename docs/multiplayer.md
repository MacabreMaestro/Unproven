# Multiplayer

Up to 32 players in one world, over Steam. One hosts it; friends join from their Multiplayer page, from their Steam friends list, or by invitation. The page is in the main menu, the pause menu and the game settings (N). The world can go to another computer while everyone plays: because an admin says so, because the host leaves, because another computer runs it better, or because the host is gone. What Steam needs: [steam.md](steam.md).

## Who does what
| Code | Job |
|---|---|
| `autoload/steam_service.gd` (`SteamService`) | Steam: signing in, the lobby, friends, invitations |
| `scripts/net/steam_peer.gd` (`SteamPeer`) | carries Godot's multiplayer over Steam's sockets |
| `autoload/net.gd` (`Net`) | the session: who is there, versions, password, removing players, changing the host. Carries messages, knows nothing about the world |
| `scripts/net/world_share.gd` (`WorldShare`) | one world on many computers: who has "the ball", the turns so far, which copy may be opened |
| `scenes/world/shared_world.gd` (`SharedWorld`) | what is said about the world, and checking what is received |
| `scenes/world/other_player.gd` (`OtherPlayer`) | another player as they are shown here: played back a little behind what was said, on the sender's own clock (each update carries its time), along a smooth curve through the updates; the delay follows how unevenly they arrive (0.07 to 0.35 s), late ones are slotted in, and it guesses ahead at most 0.25 s when they stop coming. On a vehicle (standing on it, climbing it, or in the air up to 1.5 s after leaving it) the update also says which body of which vehicle and where on it, and that is what is played back, in the frame of the vehicle as it is drawn here, so a player on a moving vehicle doesn't trail behind it; climbing, it also says how (18 bytes: the kind, how far up, the rung spacing, the ladder's frame as three halves of a quaternion), and the body is posed from that here. An update is 34 bytes, 52 climbing, 51 or 69 on a vehicle |
| `scenes/world/chat.gd` (`Chat`), `voice.gd` (`Voice`), `name_tags.gd` (`NameTags`) | text chat, push-to-talk voice, names and Local chat over players |
| `scripts/net/dedicated_server.gd` (`DedicatedServer`), `scenes/server/` | a public server on this computer, and the window that sets it up |
| `scenes/menus/multiplayer_page.gd` (`MultiplayerPage`) | the page |
| `scripts/net/local_transport.gd` (`LocalTransport`) | stands in for Steam in the automatic test |

Everyone is connected to the host only. Steam carries it, encrypted, through Valve's relays: no router settings, and players don't learn each other's addresses. The host checks what guests send and passes it on.

**A session has a Steam lobby.** Friends find the session through it (name of the world, players, version, whether there is a password), and the host only lets in who is in it. *Friends* can join by themselves; with *Only players you invite* nobody sees it. The password is checked by the host, once, when someone joins; only a hash of it is sent.

**Each machine moves its own player.** So there is no delay on your own controls. The others are shown 0.14 s late, which is what makes them move smoothly. Players don't bump into each other.

**The host does little more than the others.** Every machine works out the whole world for itself and draws only what is around its own player. Vehicles are the same: every machine makes them from the same parts and simulates them. The word of the nearest player counts for where one is (its *holder*, whom the host names once a second); the others are drawn toward that, 15 times a second while it moves and every 2 s at rest.

**Building together** is between those players only, see [vehicles/overview.md](vehicles/overview.md).

**Joining:** a map that was never drawn on is made anew from its seed, and a checksum shows whether it came out the same. Only drawn maps are sent, in parts.

**Saves:** everyone keeps a copy of the world, written when they come in, with every autosave, whenever the host changes and when they leave. Only one copy can be opened, see below. Where each player was is saved with it, under a code made from their Steam account. Time can't be stopped while others are there.

## What follows from the world alone (nothing is sent)
* **Map, ground, small things, islets, ice shelves, fjords, crevasses:** from the map and its seed.
* **Forests and bushes:** every tree from the seed and the place (`forest.h`). Each machine makes a box only for the trees near what moves on it. Season and colours follow from the date; how leaves sway and bushes bend is each machine's own.
* **Rivers and lakes:** from the map and the seed; the flow from the place, arctic ones from the date.
* **Volcanoes, smoke, icebergs, moon, stars, clouds:** from the seed, the place, the clock and the weather.
* **Weather, fog, wind and waves:** a function of the map, the seed, the clock and the weather players have set around themselves. Raindrops are each machine's own.
* **Footprints:** each machine draws them for the players it shows.

## What is sent
| What | How often | Size |
|---|---|---|
| Where a player is and looks, how it moves (its motion over the ground, keys, crouched, on the ground, swimming, bending to jump, held back by something) and when it was said | 20 times a second while it changes, else once a second | 35 bytes |
| Weather someone set around them | when it changes or they have gone 3 km, and every 10 s | 80 bytes for each patch |
| The clock | every 5 s | about 30 bytes |
| Lightning (made near each player, once for players close together) | per strike | 28 bytes |
| Where held vehicles are | 15 times a second while they move, every 2 s at rest | per body |
| Chat (Local goes to everyone and is shown only within 50 m; at most 5 messages in 5 s; channel 3 is an admin's /announce, taken only from an admin) | per message | the text, up to 200 characters |
| Voice (only to players within 60 m of the speaker) | while T is held | 16 kB/s per speaker (16 kHz, mu-law) |
| How everyone is doing (ping, frames, work) | every 2 s | about 60 bytes per player |

The controls of a vehicle (steering, throttle, brake, handbrake, the gear picked) go along with where it is; who sits down where is sent as it happens, 9 bytes. The host gathers quick messages and sends each player the newest ones together, 30 times a second at most. Players more than 3 km apart hear of each other's movements once a second. Measured: a host sends about 1 kB/s to two guests while one of them walks. Calculated for the worst case, 32 players running around in one place: about 400 kB/s up for the host, 13 kB/s for a guest.

## One world, many copies
A shared world has an id of its own (names may be the same), a number of the present **turn**, and the last ten turns with who hosted and when. Whoever hosts has **the ball**: their copy *is* the world. When the world moves to another computer, the old host first gives the ball away (on disk too), then the new one takes it and the next turn begins. So there may for a moment be nobody with the ball, but never two.

* After everyone has left, only the player who hosted last can open the world. The other copies say whose computer it is on; they are brought up to date when their player joins.
* **Admins** (for now: who opened the world to others first) can remove players, make someone else the host, close the server, and bring back the state an earlier turn ended in, if anyone present has it. They can also go on from their own copy when whoever has the ball doesn't come back. That begins a turn too. In the game settings (N → General → Server) they switch Global chat and names and chat over players on or off for everyone; both are saved with the world. Should the other version turn up after all, the higher turn counts, and the other one appears among the turns that can be brought back.
* **Persistent:** when its owner leaves, the world goes on with another player. Otherwise it closes, and the ball comes back to the owner.

**Not possible without a server of our own:** getting the newest state while everyone who has it is offline. Steam offers two ways once the game has its own app id (neither works properly with the test app): a file attached to a Steam leaderboard entry, or a hidden Workshop item. Both would let the last host leave a copy that others can fetch, encrypted with a key only the players of that world have. Until then, going on from a copy is the way out.

## Changing the host
* **Planned** (`Net._give_to()`): the new host opens its side first. Only if that works does the ball go and is everyone told. The game goes on meanwhile; changes made in those moments are sent again to the new host. If the new host disappears before it has begun, the next player takes over.
* **The host leaves:** the same, to the computer that runs the world best.
* **Another computer runs it clearly better** for a minute (`Net.fitness()`: frames per second, then spare time, then ping): the same, at most every five minutes, never while someone is joining, and only if the server allows it.
* **The host crashes or loses its connection:** everyone notices within about 10 seconds and knows the same order (who joined first). The first one still there takes over and the others connect to them.
* Nobody loads anything again: every machine already has the whole world.

**When a connection breaks, who is cut off?** Nobody can know at once, so:
* A guest first tries the old host again. The only guest does so for up to 40 s while Steam says the host is still there.
* Someone without a connection to Steam never takes over.
* A new host to whom nobody comes within 35 s, though Steam says the others are still there, gives the ball back and leaves.
* A host who loses the last guest without a goodbye goes on, but the copy is marked: opening it later asks first.
* A host who finds the session running elsewhere with a higher turn gives up its ball.

## Chat

* Three tabs: Local (within 50 m), Global (the world can switch it off) and System. Closed, the newest lines show in the corner for a few seconds, each marked with where it came from ("(local) Ada: Hello") and counted as read; open, a line in another tab shows as a red number on it.
* System lines: notices everyone gets alike (each copy makes its own: a welcome when someone comes in, joins and leaves), lines for one player (what a command says) and an admin's announcements.
* A line beginning with "/" is a command (`ChatCommands`, in `scripts/ui/chat_commands.gd`), never a message. Typing "/" lists them, /help first; Up and Down choose, Tab or Enter takes one. /help, /help <command>, /clear, /settings (a small window: always show the chat, hide system lines, times, text size; Settings "chat"), /players, and /announce for admins. A new command is one `commands.add()` in `Chat._add_commands()`: /help and the suggestions find it by themselves.

## Public servers
`unproven.exe -- --server-setup` (or Multiplayer → Public Servers → *Set Up a Server*) opens a window in which a world, a name, who can join, the number of players and a password are chosen. It starts the server: the same game without a window (`ServerRunner`), which hosts a saved world, and which can be closed only there or by its admin. The programs talk through files in `user://server` (`DedicatedServer`).

* **The list** is made of Steam's public lobbies. The ping shown is Steam's estimate.
* **It needs Steam**, running and signed in on that computer, and plays under that account. Whoever sits there can play as well: their game connects to the server directly (port 27115, reachable from that computer only), as Steam can't connect an account with itself. They are the admin.
* **The world stays there** unless "may move" is on. Then it goes to players' computers like any shared world, and comes back when the server is the fittest or the last one left. Whoever hosts decides what happens in the world, so this is for people who trust each other.
* **The server is a member of the session** without a character (`roster[...].server`); players beside it on the same computer are marked `local`, and the world never goes to them.
* Steam also has real game servers, which need no signed-in account and can run on rented Linux machines. They need a game id of our own and the server edition of GodotSteam.

## Rules
* Send **places** (`to_world()`, `get_body_place()`), never scene positions: every machine has its own origin. A place may come from another copy of the map; `frame_at()` and `set_body_place()` take the nearest.
* Game rules must not read the camera, view settings or photo mode.
* Randomness that affects the game comes from the seed or is decided on one machine and sent.
* Check everything that is received: size, range, finite numbers. Objects are never decoded.
* All players need the same version of the game.

## Not there (yet)
* A choice of looks. Voice chat has been tried only through the test (a tone from one copy heard at another), not yet with real microphones between two computers.
* Bans that outlast a session.
* Players bumping into each other. Another player on a moving vehicle is shown 0.14 s behind it.
* Pushing a vehicle that another player holds: their computer decides.

## Tests
* `res://scenes/tests/net_self_test.tscn` starts three copies of the game on this computer that join (one with a wrong password), walk, are cut off, hand over, lose their host, bring back an earlier turn, chat (Local, Global, typing, Global switched off), talk (a tone sent as voice), remove each other and close the server, checking after every step that only one has the ball (part of `tools/run_tests.ps1`). It uses `LocalTransport`, as one Steam account can't join itself.
* `res://scenes/tests/steam_check.tscn` tries the real Steam with one account: the lobby, and a host and a guest in one process. Needs Steam running.
* **By hand, with two accounts:** joining from the page, by invitation and from the friends list; changing the host; pulling the host's network cable.
