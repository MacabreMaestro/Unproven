# Steam

## Now: Valve's test game
The project uses app id **480** ("Spacewar"), which Valve offers for trying things out. Multiplayer works with it: lobbies, friends, invitations, relays. What to know:

* Both players need Steam running, on two computers with two accounts that are friends.
* Your friends see you playing "Spacewar" once you have opened the Multiplayer page. While 480 is used, the game doesn't start Steam before that.
* An invitation only reaches a game that is already running: accepting it otherwise starts Spacewar. Start Unproven and open the Multiplayer page first.

## Your own app (only you can do this)
1. Sign up at <https://partner.steamgames.com>: agreements, tax and bank details, and the fee Steam takes per game. Steam checks the details, which can take some days.
2. Create an app. It stays invisible as long as you don't release it. Note its **app id**.
3. In the app's admin page:
   * **SteamPipe → Depots**: three depots: app id + 1 for Windows, + 2 for Linux + SteamOS, + 3 for macOS, each limited to its system. Add them to the packages that are there ("Developer Comp" at least), or nobody can download them.
   * **Installation → General**: a launch option for each system: `unproven.exe`, `unproven.x86_64`, `Unproven.app`.
   * **SteamPipe → Builds**: a branch called `private`, with a password.
   * **Publish** the changes. This makes the settings count; it doesn't release the game.
4. In `project/project.godot` set `[steam] initialization/app_data/app_id` to your app id. From then on the game starts Steam at once, and invitations start the game.

## Building
* Windows, on this computer: `tools\export.ps1` → `build/export/windows`.
* All three systems: on GitHub, Actions → *Release builds* → Run workflow. Download the three results and unpack them into `build/export/windows`, `linux` and `macos` (there, unpack `unproven.zip` too, best on a Mac so that the program stays executable).

## Uploading
Get [steamcmd](https://developer.valvesoftware.com/wiki/SteamCMD) from Valve, then:

```powershell
tools\steam_upload.ps1 -AppId 1234560 -User your_steam_login -SteamCmd C:\steamcmd\steamcmd.exe -Preview
```

`-Preview` only checks; leave it out to upload. steamcmd asks for your password and Steam Guard code itself. The build goes to the branch `private`. To play it, open the game's properties in Steam → Betas, enter the branch's password, and choose the branch. People outside your Steamworks account need a key you request for them there.

## What is not settled
* **macOS:** the app has only a local signature. Apple asks for a paid developer account and "notarization" before a Mac opens a program without complaint. Steam downloads usually start all the same, but it hasn't been tried.
* **Linux and macOS** builds have not been played on real machines yet.

## GodotSteam
`project/addons/godotsteam` holds the 64-bit desktop libraries of GodotSteam 4.24 (MIT licence) with Valve's `steam_api` library. `tools/add_godotsteam.ps1` puts in another version and explains the one change made to it. Everything the game uses of it is in `autoload/steam_service.gd` and `scripts/net/steam_peer.gd`.
