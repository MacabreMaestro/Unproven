# The Proving Grounds launcher

Players get Unproven through the Proving Grounds launcher. The launcher lives in its own public
repository, [MacabreMaestro/Proving-Grounds](https://github.com/MacabreMaestro/Proving-Grounds).
Its README covers downloading, how releases work, publishing and testing.

## Publishing a version of Unproven

Every release has Windows, Linux and macOS; nothing is published without all three.

1. Commit and push everything: the version in `project/project.godot` must be the one being
   released, and GitHub builds Linux and macOS from what is pushed.
2. Run `tools/release.ps1 -NotesFile notes.md` (Markdown; the launcher shows it as "What's New").
   - It starts the "Release builds" workflow of GitHub Actions on that commit, for Linux and macOS.
   - Meanwhile it exports Windows here (`tools/export.ps1`), then waits for the workflow (about
     30 minutes) and downloads its builds.
   - It then publishes all three with `tools/publish.py` of the Proving Grounds checkout beside
     this one (`C:\Dev\Proving-Grounds`), as the release `unproven-v<version>`.
   - It needs Python 3 and the GitHub CLI, signed in.
3. Launchers that are open find it within 30 minutes, download it and check it. Players get it
   when they next press Play.

`-CiRun <id>` uses a "Release builds" run that already built this commit instead of starting one.
`-DryRun` makes the files without publishing them.

## How it turned out against the plan

The plan (the version before this one of this file) was followed, with these changes:

- **Built with Godot 4.8 (GDScript), not Tauri.**
  - Neither Rust nor Node was installed here, and downloading their toolchains needed permission.
  - Godot was ready, with export templates for all three systems, and is the tool this project
    already uses.
  - The price is size: about 38 MB to download instead of about 10.
- **Releases live in the public Proving Grounds repository**, which holds the launcher's code too.
  Each game has a tag prefix (`unproven-v`), and the games are listed in `launcher/catalog.json`.
  Only launcher releases are marked "Latest", so the download links always give the newest launcher.
- **No signed manifest yet.** Downloads come over HTTPS from GitHub and are checked against
  `SHA256SUMS.txt` (or GitHub's own digest). A signature would also guard against someone
  publishing in the repository who shouldn't; it can be added later.
- **Not built yet:**
  - a copy of the saves before an update (old worlds don't load in new versions anyway);
  - resuming a download that was cut off (it starts again at the next check);
  - a channel for test versions;
  - code signing, and an installer (the launcher is one program to unzip anywhere).
