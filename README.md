# BuildGame

Physics-based building game: Godot 4.6 front end, C++ GDExtension back end with its own Jolt Physics world.

| Part | Where |
|---|---|
| Pure C++ simulation (Jolt, no Godot) | `src/core/` → static lib `bg_core` |
| Godot-facing C++ glue | `src/gdext/` → `project/bin/windows/buildgame.*.dll` |
| Godot project (scenes, menus, GDScript flow/UI) | `project/` |
| C++ unit tests (doctest) | `tests/` |
| Pinned dependencies (git submodules) | `extern/godot-cpp` @ 10.0.0-stable, `extern/JoltPhysics` @ v5.7.0, `extern/doctest` |

## One-time setup
* Visual Studio 2026 with **Desktop development with C++**; Git, CMake ≥ 3.25, Ninja, Python 3.
* User environment variables `GODOT4` (Godot GUI exe) and `GODOT4_CONSOLE` (the `_console.exe` next to it).
* Clone with `git clone --recurse-submodules <url>`.

## Build / run / test
```powershell
powershell -File tools\build.ps1            # preset: dev (default) | debug | release
powershell -File tools\run_tests.ps1        # build + C++ unit tests + headless Godot smoke test
& $env:GODOT4 --path project --editor       # open the Godot editor
```
In VS Code: pick the **Dev** configure preset, `Ctrl+Shift+B` to build, F5 to launch Godot under the C++ debugger.

Dev shortcuts: **F3** debug overlay · **Esc** pause / back · `& $env:GODOT4_CONSOLE --path project -- --screenshot=C:/temp/shot.png` captures the screen after 3 s.

## Docs
* `docs/SETUP_GUIDE.md`: full toolchain setup and troubleshooting
* `docs/architecture.md`: layering rules, what exists, roadmap
* `docs/EXTENDING.md`: recipes (new C++ node, singleton, scene, input action, setting, rename, version bump)
* `docs/decisions/`: decision records

"BuildGame" is the internal codename; the player-facing name lives in Project Settings → Application → Config → Name.
