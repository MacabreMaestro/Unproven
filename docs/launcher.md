# The Unproven Launcher: plan

A small app anyone can download once. It always has the latest Unproven ready: it checks for new
releases, downloads them in the background while it is open, checks them, and starts the game.
It replaces sharing zips by hand.

Nothing here is built yet. This is the design and the order of work.

## What it does

1. **Check.** Fetches a small manifest of the latest release: at start, then every 30 minutes, and
   when the player presses Check Now.
2. **Download.** If the release is newer than the one installed, it downloads that release's zip
   for this platform in the background.
   - The download resumes after a break (HTTP `Range`) and shows its progress.
   - Auto-download can be turned off; there is then a Download button.
3. **Verify.** Checks the zip's SHA-256 against the manifest. A wrong or partial file is deleted and
   never installed.
4. **Install.** Unzips into a folder of its own, `versions/<version>/`, then records it as the
   current version.
   - The game being played is never overwritten: a new version goes into a new folder.
   - The previous version is kept for rollback; older ones are deleted.
5. **Play.** Starts `versions/<current>/unproven.exe` (Linux `unproven.x86_64`, macOS the `.app`),
   in its own folder.
   - Play is disabled while installing. It stays enabled while a download runs: the player keeps
     the installed version until the new one is ready.
   - Optionally, the launcher hides itself or closes while the game runs.
6. **Show.** Installed and latest version, release notes, progress, and errors in plain words
   ("No connection: Unproven 0.2.16 is ready to play").

## Where releases live

**The code repository is private, so its releases can't be downloaded by players.** GitHub
release files of a private repository need a token, and a launcher must never ship one.

| Option | Cost | Notes |
|---|---|---|
| **A separate public repository for releases only** (e.g. `Unproven-releases`): no code, only releases with the zips and the manifest | Free | **Recommended.** The code stays private. GitHub hosts the files for free with no bandwidth bill. A public repository also gets free Actions minutes, but it has no code to build. |
| Make the code repository public | Free | Simplest technically, but it publishes the code. |
| A bucket of your own (Cloudflare R2, Backblaze B2) | Low (R2 has free egress) | Most control; another account and its keys to look after. |
| itch.io with `butler` | Free | itch's own app and channels; it is a store page, not your own launcher. |

### Release layout

Each release is tagged `v0.2.16` and holds:

- `Unproven-0.2.16-windows.zip` (later also `-linux.tar.gz`, `-macos.zip`);
- `latest.json`, the manifest:

```json
{
  "version": "0.2.16",
  "date": "2026-12-27",
  "notes": "Ladders, climbing, ledge grabs; players on vehicles in multiplayer.",
  "min_launcher": "1.0.0",
  "files": {
    "windows": {"url": "https://github.com/<owner>/Unproven-releases/releases/download/v0.2.16/Unproven-0.2.16-windows.zip",
                "size": 45502151, "sha256": "…"}
  }
}
```

### Fetching it

The launcher fetches `https://github.com/<owner>/Unproven-releases/releases/latest/download/latest.json`.

- That address always points at the newest full release.
- It is a plain file download, so the GitHub API limit (60 calls an hour per address without a
  token) does not apply.
- Pre-releases (a Playtest channel) are listed with the API
  (`GET /repos/<owner>/Unproven-releases/releases`), at most every 30 minutes.

## Publishing a release: `tools/release.ps1`

Making a release must be one command, because only Windows builds locally while Actions is
blocked by billing. The script:

1. Refuses a dirty tree, or a version that already has a release.
2. Runs `tools/export.ps1` and zips `build/export/windows` as `Unproven-<version>-windows.zip`
   (the version comes from `project/project.godot`).
3. Computes size and SHA-256, and writes `latest.json` with the notes given (`-Notes "…"`).
4. Signs `latest.json` (see Safety) as `latest.json.sig`.
5. Runs `gh release create v<version> --repo <owner>/Unproven-releases` with the files (add
   `--prerelease` for Playtest), and tags the commit in the code repository.

With Actions working again, `.github/workflows/release.yml` can do the same for all three
platforms and upload to the releases repository with a token kept as a secret.

## Building the launcher

| Choice | Size | For | Against |
|---|---|---|---|
| **Tauri 2 (Rust + the system web view)** | about 5–10 MB | Small; Windows, Linux and macOS; installers (NSIS/MSI, AppImage/deb, dmg); its own signed self-update (`tauri-plugin-updater`); HTTP, zip and SHA-256 crates | A second language (Rust) and toolchain |
| Godot 4 (GDScript), like the game | about 40–90 MB | Same tools, theme and UI code as the game; `HTTPRequest` downloads; `ZIPReader` unzips | Large for a launcher unless built with a stripped template; no ready-made self-update or installer |
| Electron | 100 MB or more | Familiar web tools | Heaviest; a whole browser for a download button |
| .NET (WinForms/WPF) | about 1–60 MB | Easy on Windows | Windows only |

**Recommended: Tauri 2.** Size, installers and safe self-update come with it, and those are the
hard parts. The window can copy the game's look: its colors, the Title Case buttons, plain wording.
A Godot launcher is a fair second choice if one toolchain matters more than size.

### Layout (Tauri)

- `launcher/src-tauri/` (Rust) holds the work:
  - `manifest.rs`: fetch, check the signature, compare versions;
  - `download.rs`: streamed download with `Range` resume, progress events, SHA-256;
  - `install.rs`: unzip into `versions/<v>.partial`, rename to `versions/<v>` when done, write
    `state.json`, delete all but the last two versions;
  - `play.rs`: start the game, watch whether it is still running.
- `launcher/src/` is the window: plain HTML and CSS, no framework needed.
- Its data folder is `%LOCALAPPDATA%\Unproven Launcher\` (Linux `~/.local/share/unproven-launcher/`,
  macOS `~/Library/Application Support/Unproven Launcher/`):
  - `state.json` holds the installed versions, current version, channel and settings;
  - `versions/0.2.16/` holds the unzipped game;
  - `downloads/` holds partial downloads, resumed next time.

### The window

- **Title**, with the installed version and "Update available: 0.2.17" when there is one.
- **Play**: a large button showing "Play", "Downloading 42 %", "Installing…" or "Download".
- **Release notes** of the latest version.
- **Settings**: Download Updates Automatically (on), Channel (Stable / Playtest), Install Folder,
  Close the Launcher While Playing, Open Game Folder, Open Logs Folder (the game's user folder).

## Safety

- **HTTPS only.** The SHA-256 of every zip comes from the manifest.
- **The manifest is signed.** Make one ed25519 key pair (with `minisign`, or Tauri's
  `tauri signer generate`).
  - The public key is built into the launcher.
  - `release.ps1` signs with the private key, kept only on your computer.
  - The launcher refuses a manifest whose signature doesn't check, so no one can push a
    different game through it.
- **Its own updates** use Tauri's updater, which is signed the same way.
- **Unzipping is checked.** It refuses entries with `..` or absolute paths, so a zip can't write
  outside its folder.
- **Windows SmartScreen** warns about unsigned apps ("Windows protected your PC").
  - Signing the launcher (and ideally the game) with a code-signing certificate removes the
    warning. Azure Trusted Signing costs about 10 USD a month; certificates from other sellers
    cost more.
  - Until then, players press More Info, then Run Anyway, once.
- **macOS** needs an Apple Developer account (99 USD a year) to sign and notarize. Without it,
  players must allow the app in System Settings.

## The game's side

- **Saves and settings** are in the game's user folder (`%APPDATA%\Godot\app_userdata\Unproven`),
  not in the install folder. Updates and rollback never touch them.
  - Old worlds don't load in new versions, so the launcher copies `saves/` to
    `saves-backup-<old version>/` before switching to a new version. The player can then go back
    with Rollback.
- **Multiplayer versions.** The game already turns away a player on another version
  (`Net`: "The host plays version 0.2.17 of the game, you have 0.2.16.").
  - The launcher keeps everyone current, so this becomes rare.
  - The message could add "Update in the launcher." once there is one.
- **Steam.** If Unproven goes on Steam, Steam does all of this for Steam players. The launcher is
  for playtests until then.

## Order of work

1. **The releases repository and `tools/release.ps1`** (about half a day): the public repository,
   signing keys, the first release with `latest.json`. From then on, a release is one command.
2. **Launcher, first working version, Windows** (2–4 days): check, download with progress,
   verify, install into a version folder, Play. No self-update yet; it is shared as an installer
   once.
3. **Making it solid** (1–2 days): resumed downloads, rollback, the saves backup, release notes,
   no connection handled, the Playtest channel, Close While Playing.
4. **Self-update and installers** (1 day): Tauri updater, the NSIS installer with Start menu
   shortcut and uninstaller.
5. **Linux and macOS** (1–2 days, once Actions works again or with those machines): builds of the
   game for both, the launcher's AppImage and dmg.
6. **Optional**: code signing, a "what's new" view after updating, download speed limits.

## Needs your hands

- Create the public releases repository: its name, and whether it is public.
- Generate the signing key and keep the private key safe. A lost key means a launcher update to
  replace the built-in public key.
- Fix the GitHub Actions billing for Linux and macOS builds.
- Decide whether to pay for code signing, Windows and/or macOS.
- Install Rust and the Tauri prerequisites (Visual Studio Build Tools are already there; WebView2
  ships with Windows 11).
