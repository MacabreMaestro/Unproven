# Godot + Jolt + C++ (GDExtension) setup guide for a physics-heavy building game

**Target machine:** Windows 11 with Visual Studio Community 2026 (installed, but the C++ workload isn't) and Godot 4.6.1 (.NET build) in `Documents\Godot`.

> ✅ **Verified 2026-12-13:** this exact setup was scaffolded in `C:\Dev\Unproven` and built cleanly with the `dev`, `debug` and `release` presets (MSVC 14.50, CMake 4.4.4, Ninja 1.13.2, Python 3.13). The unit test and the Godot headless smoke test pass, and the editor and game launch without errors.
>
> ℹ️ **This guide is a record of how the project was first set up (v0.1.0).** The toolchain steps (1 to 4) still hold; the code listings, file layout, scene flow and plans in steps 5 to 14 are that first snapshot, and the files in the repository are what counts. What has changed since:
> * **Godot is 4.8** (the Steam edition, or any standard 4.8+ build). The tools find the Steam install by themselves (`tools/find_godot.ps1`); `GODOT4_CONSOLE` is needed only for another place, and `GODOT4` only for VS Code's launch configurations. The 4.6.1 steps below are kept as they were done.
> * The old smoke-test scene is now `scenes/benchmark/performance_benchmark.tscn`; the tests are listed in `docs/architecture.md` and run with `tools\run_tests.ps1`.
> * GitHub Actions exist (`.github/workflows/ci.yml`, `release.yml`), and the plans of step 14 became what `docs/architecture.md` and [docs/vehicles/](vehicles/README.md) describe.

**Versions pinned in this guide (checked on 2026-12-13):**

| Component | Version | Why this version |
|---|---|---|
| Godot | **4.6.1-stable** (standard build, see Step 1) | The version you already have |
| godot-cpp | **`10.0.0-stable`** | godot-cpp now has its own version numbers. v10 targets Godot 4.3 to 4.8 through `api_version` |
| Jolt Physics | **`v5.7.0`** | Latest release |
| doctest | latest `v2.4.x` tag | Single-header unit-test framework for the pure-C++ core |
| CMake | 3.25 or newer (winget installs 4.x) | Needed by godot-cpp, Jolt and the template |
| Compiler | MSVC from VS 2026 "Desktop development with C++" | The standard Windows toolchain for Godot extensions |

> **If you change Godot versions later:** change `GODOTCPP_API_VERSION` and `compatibility_minimum` (Steps 6 and 7) to the *oldest* Godot version you want to support. An extension built for an older API keeps working on newer Godot, but not the other way round.

---

## 0. Architecture decisions (read first; they shape every later step)

### 0.1 Which Jolt?
Godot has shipped Jolt **built in** since 4.4, and new projects use it by default. The old `godot-jolt` extension repo is in maintenance mode, so **do not install it**.

There are two ways to use Jolt from C++:

| | A) Godot's built-in Jolt, through `PhysicsServer3D` | B) **Your own Jolt (`jrouwe/JoltPhysics`) linked into your GDExtension** ✅ |
|---|---|---|
| Access to Jolt features | Only what Godot exposes (generic bodies, joints and areas) | Everything: constraints, breakable joints, soft bodies, custom shapes, contact listeners, step listeners, multithreaded job system, double precision |
| Control of the simulation loop | Godot owns it | You own it (substeps, determinism, pausing parts of the world, multiple worlds) |
| Cost | Zero setup | Some setup (this guide), and you sync transforms to rendering yourself |

**Recommendation for a "highly technical, mostly C++" building game: use B.** Your structures, parts, joints, stress and breakage all live in *your* Jolt `PhysicsSystem` inside C++. Keep Godot's built-in Jolt as the project's physics engine anyway (Step 5). It handles incidental things such as UI picking and simple `Area3D` triggers.

⚠️ **Consequence to remember:** bodies in your Jolt world and bodies in Godot's physics world **cannot see each other**. Anything that must collide with structures (the player, vehicles, projectiles) must eventually live in *your* world. For the player that means `JPH::CharacterVirtual` in C++, not a Godot `CharacterBody3D`. This guide sets things up so that's easy later.

### 0.2 Code layering (what keeps the project expandable)

```
┌──────────────────────────────────────────────────────────────┐
│ project/   Godot project: scenes, menus, HUD, flow (GDScript)│  ← light, easy, fast iteration
├──────────────────────────────────────────────────────────────┤
│ src/gdext/ C++ GDExtension glue: Godot nodes/resources that  │  ← thin: converts types,
│            wrap the core, render sync, bound API for GDScript │    exposes API, no game logic
├──────────────────────────────────────────────────────────────┤
│ src/core/  Pure C++ + Jolt. NO Godot headers.                │  ← all heavy logic: physics,
│            physics, building, worldgen, sim, serialization   │    structures, generation
└──────────────────────────────────────────────────────────────┘
```
* `unp_core` is a **static library** that doesn't depend on Godot. You can unit-test it in milliseconds without launching Godot, profile it on its own, and later run it on a dedicated server or a worker thread.
* `unproven` (the DLL Godot loads) = `unp_core` + godot-cpp + glue.
* GDScript only does flow, UI and data wiring. It never loops over bodies every frame in shipped code.

### 0.3 Build system: CMake (not SCons)
godot-cpp supports both. **CMake** wins here because Jolt is CMake-native, VS Code's CMake Tools works with presets, `ctest` runs the unit tests, and you get one `CMakePresets.json` for VS Code, the terminal and CI. godot-cpp's code generator still needs **Python**, but you don't need SCons.

### 0.4 Precision
Jolt can store positions as doubles (`DOUBLE_PRECISION`), which helps for large generated worlds. Godot can stay single-precision. You convert to float for rendering and later add a floating origin. **This guide starts with it OFF but wires a switch (`UNP_DOUBLE_PRECISION`).** Always write positions as `JPH::RVec3` / `JPH::RMat44` (never `Vec3`) so turning it on later is a recompile, not a rewrite.

---

## 1. Install the toolchain

Open **PowerShell** (normal, not admin unless winget asks).

### 1.1 Command-line tools
```powershell
winget install --id Git.Git -e
```
```powershell
winget install --id Kitware.CMake -e
```
```powershell
winget install --id Ninja-build.Ninja -e
```
```powershell
winget install --id Python.Python.3.13 -e
```
```powershell
winget install --id Microsoft.VisualStudioCode -e
```
Then **close and reopen PowerShell** so `PATH` updates.

> Run installers **one at a time**. If an MSI-based installer (Git, CMake, Python) runs while the Visual Studio Installer is working, VS fails with *"Another installation is already in progress" (1618)*. The workload then shows as installed, but it's incomplete and `vswhere` won't find MSVC. The fix is to rerun the VS modify step once nothing else is installing.
> If PowerShell says `winget` isn't recognized, call it by full path: `& "$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe" install ...`

> Python gotcha: if `python --version` opens the Microsoft Store, turn off **Settings → Apps → Advanced app settings → App execution aliases → python.exe / python3.exe**.

### 1.2 MSVC compiler (add the C++ workload to your existing VS 2026)
Open **Visual Studio Installer → Visual Studio Community 2026 → Modify**, tick **Desktop development with C++** (keep the default recommended components: MSVC, Windows SDK, C++ CMake tools), then click **Modify**. You can also do it from the command line:
```powershell
& "C:\Program Files (x86)\Microsoft Visual Studio\Installer\setup.exe" modify --installPath "C:\Program Files\Microsoft Visual Studio\18\Community" --add Microsoft.VisualStudio.Workload.NativeDesktop --includeRecommended
```

### 1.3 Godot: use the standard build in a stable path
> Now: Godot 4.8 or newer. The Steam edition works without any of the variables below (see the note at the top).

You have the **.NET (mono)** build. GDExtension works in it, but you don't need C#, and the .NET build expects a .NET SDK and adds C# tooling. Download the **standard** Godot 4.6.1 Windows x86_64 build from godotengine.org (Download → Windows → *Godot Engine*, not *.NET*) and unzip it to:
```
C:\Tools\Godot\Godot_v4.6.1-stable_win64.exe
C:\Tools\Godot\Godot_v4.6.1-stable_win64_console.exe
```
Then tell scripts where Godot is, once:
```powershell
[Environment]::SetEnvironmentVariable('GODOT4', 'C:\Tools\Godot\Godot_v4.6.1-stable_win64.exe', 'User'); [Environment]::SetEnvironmentVariable('GODOT4_CONSOLE', 'C:\Tools\Godot\Godot_v4.6.1-stable_win64_console.exe', 'User')
```
When you upgrade Godot, you change these two variables and nothing else.

### 1.4 Allow your local build scripts to run
```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

### 1.5 Verify (new PowerShell window)
```powershell
git --version; cmake --version; ninja --version; python --version; & $env:GODOT4_CONSOLE --version
```
Expected: git 2.x, cmake ≥ 3.25, ninja 1.x, Python 3.x, `4.6.1.stable.official...`.

---

## 2. Repositories you will use

| Repo | URL | How it's used |
|---|---|---|
| **Your game** | `https://github.com/<you>/Unproven` (private; you create it) | Root repo |
| godot-cpp | `https://github.com/godotengine/godot-cpp` | git submodule, tag `10.0.0-stable` |
| JoltPhysics | `https://github.com/jrouwe/JoltPhysics` | git submodule, tag `v5.7.0` |
| doctest | `https://github.com/doctest/doctest` | git submodule, latest `v2.4.x` tag |
| godot-cpp-template (reference only) | `https://github.com/godotengine/godot-cpp-template` | Don't clone it. Compare against it if a godot-cpp API changes |
| ~~godot-jolt~~ | `https://github.com/godot-jolt/godot-jolt` | **Don't use**: superseded by Jolt built into Godot |

Submodules pin exact versions, so every machine and CI run builds the same thing. You upgrade them deliberately with one commit.

---

## 3. Create the repo and folder layout

> Put the repo **outside OneDrive-synced folders** (Documents and Desktop are often synced). OneDrive locks DLLs and slows builds. Use `C:\Dev`.

```powershell
New-Item -ItemType Directory -Force C:\Dev\Unproven; Set-Location C:\Dev\Unproven; git init -b main
```
```powershell
git submodule add https://github.com/godotengine/godot-cpp extern/godot-cpp; git -C extern/godot-cpp checkout 10.0.0-stable
```
```powershell
git submodule add https://github.com/jrouwe/JoltPhysics extern/JoltPhysics; git -C extern/JoltPhysics checkout v5.7.0
```
```powershell
git submodule add https://github.com/doctest/doctest extern/doctest; git -C extern/doctest tag --list "v2.4.*"
```
Check out the highest tag that last command printed, for example `git -C extern/doctest checkout v2.4.12`.

Create the folders:
```powershell
"src/core/physics","src/core/building","src/core/worldgen","src/core/sim","src/core/common","src/gdext/nodes","tests","tools","docs/decisions","project/bin","project/autoload","project/scenes/main","project/scenes/menus","project/scenes/world","project/scenes/tests","project/scripts/ui","project/assets","project/data","project/addons" | ForEach-Object { New-Item -ItemType Directory -Force $_ | Out-Null }
```

### Final layout (✅ = created in this guide, 🔜 = placeholder for later projects)
```
C:\Dev\Unproven\                     ← git root; open THIS folder in VS Code
├─ .vscode\                           ✅ settings, tasks, launch, extensions
├─ extern\                            ✅ submodules (never edit)
│  ├─ godot-cpp\  JoltPhysics\  doctest\
├─ src\
│  ├─ core\                           ← pure C++ + Jolt (static lib unp_core). No Godot includes!
│  │  ├─ physics\                     ✅ jolt_runtime, layers, physics_world
│  │  ├─ building\                    🔜 part defs, structure graph, joints, stress/breakage
│  │  ├─ worldgen\                    🔜 noise, chunks, heightfield/mesh shapes
│  │  ├─ sim\                         🔜 fixed-step clock, command queue, save/load
│  │  └─ common\                      🔜 ids, math helpers, logging
│  └─ gdext\                          ← Godot-facing glue (unproven.dll)
│     ├─ register_types.h/.cpp        ✅ extension entry point
│     ├─ convert.h                    ✅ Jolt ↔ Godot math
│     └─ nodes\unp_physics_world.*     ✅ first node; later UnpStructure, UnpWorldChunk, UnpBuildTool…
├─ tests\                             ✅ doctest unit tests for unp_core
├─ project\                           ← Godot project; open THIS folder in Godot
│  ├─ project.godot
│  ├─ bin\unproven.gdextension       ✅ (bin\windows\*.dll is build output, git-ignored)
│  ├─ autoload\game.gd                ✅ global flow/state
│  ├─ scenes\main\boot.tscn           ✅ entry scene
│  ├─ scenes\menus\                   ✅ main_menu (stub), 🔜 pause, settings, load
│  ├─ scenes\world\                   🔜 world.tscn (the game)
│  ├─ scenes\tests\                   ✅ physics_smoke_test.tscn
│  ├─ scripts\ui\                     🔜 HUD and menu scripts
│  ├─ assets\                         🔜 models, textures, materials, audio, fonts
│  ├─ data\                           🔜 .tres part definitions, tuning data
│  └─ addons\                         🔜 editor plugins (your build editor tooling)
├─ tools\build.ps1, run_tests.ps1     ✅ terminal/CI entry points
├─ docs\architecture.md, decisions\   ✅ write down decisions as you make them
├─ CMakeLists.txt  CMakePresets.json  ✅
└─ .gitignore  .gitattributes  .editorconfig  README.md   ✅
```

---

## 4. Git hygiene files

**`.gitignore`**
```gitignore
# Build trees
/build/
/out/

# Godot cache (regenerated). NOTE: *.import files MUST be committed in Godot 4.
.godot/

# Compiled extension (rebuilt from source); keep the .gdextension file
/project/bin/*/

# MSVC by-products
*.pdb
*.ilk
*.exp
*.lib
*.obj

# Editors / OS
.vs/
.vscode/*
!.vscode/settings.json
!.vscode/tasks.json
!.vscode/launch.json
!.vscode/extensions.json
Thumbs.db
.DS_Store
```

**`.gitattributes`** (consistent line endings, and Git LFS for large binary assets)
```gitattributes
* text=auto eol=lf
*.ps1 text eol=crlf
*.bat text eol=crlf

# Large binaries via Git LFS (run `git lfs install` once)
*.png  filter=lfs diff=lfs merge=lfs -text
*.jpg  filter=lfs diff=lfs merge=lfs -text
*.exr  filter=lfs diff=lfs merge=lfs -text
*.hdr  filter=lfs diff=lfs merge=lfs -text
*.glb  filter=lfs diff=lfs merge=lfs -text
*.blend filter=lfs diff=lfs merge=lfs -text
*.wav  filter=lfs diff=lfs merge=lfs -text
*.ogg  filter=lfs diff=lfs merge=lfs -text
*.ttf  filter=lfs diff=lfs merge=lfs -text
```
```powershell
git lfs install
```
(Git for Windows includes LFS. Check GitHub's LFS storage quota before committing large art.)

**`.editorconfig`**
```ini
root = true
[*]
charset = utf-8
end_of_line = lf
insert_final_newline = true
[*.{cpp,h,hpp}]
indent_style = tab
indent_size = 4
[*.gd]
indent_style = tab
[*.{json,yml,yaml,md}]
indent_style = space
indent_size = 2
```

---

## 5. Create the Godot project

1. Run `C:\Tools\Godot\Godot_v4.6.1-stable_win64.exe` → **Create**.
2. **Project Path:** `C:\Dev\Unproven\project`. **Renderer:** Forward+. **Version Control Metadata:** **None** (you already made the git files).
3. Once the editor opens, go to **Project → Project Settings** and turn on **Advanced Settings**:
   * **Physics → 3D → Physics Engine** = `Jolt Physics` (probably already set). Click **Save & Restart** if you changed it.
   * **Physics → Common → Physics Ticks per Second** = `60`. **Max Physics Steps per Frame** = `8`.
   * **Debug → GDScript → Warnings → Untyped Declaration** = `Warn` (pushes you toward typed GDScript, which is faster and catches bugs).
4. Close Godot for now. The extension doesn't exist yet.

---

## 6. CMake build files

### `CMakeLists.txt` (repo root)
```cmake
cmake_minimum_required(VERSION 3.25)
project(Unproven VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)        # needed for Linux .so later

# ONE MSVC C runtime for every target (godot-cpp, Jolt, ours). Must be set
# BEFORE add_subdirectory(godot-cpp): godot-cpp only sets it if it's unset.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
# Debug info embedded in .obj (/Z7): avoids PDB-locking with parallel Ninja builds.
set(CMAKE_MSVC_DEBUG_INFORMATION_FORMAT "Embedded")

set(UNP_GODOT_PROJECT_DIR "${CMAKE_SOURCE_DIR}/project")
option(UNP_BUILD_TESTS       "Build C++ unit tests"                    ON)
option(UNP_DOUBLE_PRECISION  "Jolt stores positions as doubles"        OFF)

# ------------------------------------------------------------- godot-cpp
set(GODOTCPP_API_VERSION "4.6" CACHE STRING "Oldest Godot version this extension supports")
add_subdirectory(extern/godot-cpp SYSTEM)

# ------------------------------------------------------------- Jolt
set(DOUBLE_PRECISION               ${UNP_DOUBLE_PRECISION} CACHE BOOL "" FORCE)
set(USE_STATIC_MSVC_RUNTIME_LIBRARY ON  CACHE BOOL "" FORCE)  # same runtime as above
set(ENABLE_ALL_WARNINGS            OFF CACHE BOOL "" FORCE)  # don't let a new MSVC break Jolt's -Werror
set(INTERPROCEDURAL_OPTIMIZATION   OFF CACHE BOOL "" FORCE)  # faster iteration; enable for shipping
set(OVERRIDE_CXX_FLAGS             OFF CACHE BOOL "" FORCE)  # keep Jolt from rewriting global flags
set(ENABLE_INSTALL                 OFF CACHE BOOL "" FORCE)
set(GENERATE_DEBUG_SYMBOLS         OFF CACHE BOOL "" FORCE)  # we control debug info globally
foreach(_gpu JPH_USE_DX12 JPH_USE_VK JPH_USE_MTL JPH_USE_WGPU)  # GPU compute backends: not needed yet
  set(${_gpu} OFF CACHE BOOL "" FORCE)
endforeach()
add_subdirectory(extern/JoltPhysics/Build ${CMAKE_BINARY_DIR}/jolt SYSTEM)

# ------------------------------------------------------------- shared settings
function(unp_configure_target t)
  set_target_properties(${t} PROPERTIES CXX_VISIBILITY_PRESET hidden)
  if(MSVC)
    target_compile_options(${t} PRIVATE /W4 /permissive- /utf-8 /Zc:__cplusplus)
  else()
    target_compile_options(${t} PRIVATE -Wall -Wextra)
  endif()
endfunction()

# ------------------------------------------------------------- unp_core (pure C++, no Godot)
file(GLOB_RECURSE UNP_CORE_SOURCES CONFIGURE_DEPENDS src/core/*.cpp src/core/*.h)
add_library(unp_core STATIC ${UNP_CORE_SOURCES})
target_include_directories(unp_core PUBLIC src)
target_link_libraries(unp_core PUBLIC Jolt)   # PUBLIC: Jolt's defines (JPH_DOUBLE_PRECISION…) propagate
unp_configure_target(unp_core)

# ------------------------------------------------------------- unproven (the GDExtension DLL)
file(GLOB_RECURSE UNP_GDEXT_SOURCES CONFIGURE_DEPENDS src/gdext/*.cpp src/gdext/*.h)
add_library(unproven SHARED ${UNP_GDEXT_SOURCES})
target_link_libraries(unproven PRIVATE unp_core godot-cpp)
unp_configure_target(unproven)

get_target_property(GODOTCPP_SUFFIX   godot::cpp GODOTCPP_SUFFIX)    # e.g. .windows.template_debug.x86_64
get_target_property(GODOTCPP_PLATFORM godot::cpp GODOTCPP_PLATFORM)  # e.g. windows
set(UNP_BIN_DIR "${UNP_GODOT_PROJECT_DIR}/bin/${GODOTCPP_PLATFORM}")
set_target_properties(unproven PROPERTIES
  PREFIX ""
  OUTPUT_NAME "unproven${GODOTCPP_SUFFIX}"
  RUNTIME_OUTPUT_DIRECTORY "$<1:${UNP_BIN_DIR}>"   # $<1:> = no per-config subfolder
  LIBRARY_OUTPUT_DIRECTORY "$<1:${UNP_BIN_DIR}>"
  PDB_OUTPUT_DIRECTORY     "$<1:${UNP_BIN_DIR}>")
if(MSVC)
  target_link_options(unproven PRIVATE /DEBUG:FULL /OPT:REF /OPT:ICF)  # PDB even in Release builds
endif()

# ------------------------------------------------------------- tests
if(UNP_BUILD_TESTS)
  enable_testing()
  add_subdirectory(tests)
endif()
```

### `tests/CMakeLists.txt`
```cmake
file(GLOB_RECURSE UNP_TEST_SOURCES CONFIGURE_DEPENDS *.cpp)
add_executable(unp_tests ${UNP_TEST_SOURCES})
target_link_libraries(unp_tests PRIVATE unp_core)
target_include_directories(unp_tests SYSTEM PRIVATE ${CMAKE_SOURCE_DIR}/extern/doctest)
unp_configure_target(unp_tests)
add_test(NAME unp_tests COMMAND unp_tests)
```

### `CMakePresets.json`
Three presets. Note that `GODOTCPP_TARGET` is a configure-time choice, so each preset gets its own build folder.

| Preset | CMake config | Godot target | Use it for |
|---|---|---|---|
| `dev` ⭐ | Release (+PDB) | template_debug | **Daily driver.** Fast physics, still debuggable, Godot debug features on |
| `debug` | Debug | template_debug | Stepping through code, Jolt asserts on. Physics runs much slower |
| `release` | Release | template_release | Exported builds |

`dev` and `debug` both write `unproven.windows.template_debug.x86_64.dll`, so whichever you built last is the one Godot loads.

```json
{
  "version": 6,
  "cmakeMinimumRequired": { "major": 3, "minor": 25, "patch": 0 },
  "configurePresets": [
    {
      "name": "base",
      "hidden": true,
      "generator": "Ninja",
      "binaryDir": "${sourceDir}/build/${presetName}",
      "architecture": { "value": "x64", "strategy": "external" },
      "toolset": { "value": "host=x64", "strategy": "external" },
      "cacheVariables": {
        "CMAKE_CXX_COMPILER": "cl",
        "GODOTCPP_API_VERSION": "4.6"
      }
    },
    {
      "name": "dev", "inherits": "base", "displayName": "Dev (optimized, template_debug)",
      "cacheVariables": { "CMAKE_BUILD_TYPE": "Release", "GODOTCPP_TARGET": "template_debug" }
    },
    {
      "name": "debug", "inherits": "base", "displayName": "Debug (slow, asserts)",
      "cacheVariables": { "CMAKE_BUILD_TYPE": "Debug", "GODOTCPP_TARGET": "template_debug", "USE_ASSERTS": "ON" }
    },
    {
      "name": "release", "inherits": "base", "displayName": "Release (template_release)",
      "cacheVariables": { "CMAKE_BUILD_TYPE": "Release", "GODOTCPP_TARGET": "template_release", "UNP_BUILD_TESTS": "OFF" }
    }
  ],
  "buildPresets": [
    { "name": "dev", "configurePreset": "dev" },
    { "name": "debug", "configurePreset": "debug" },
    { "name": "release", "configurePreset": "release" }
  ],
  "testPresets": [
    { "name": "dev", "configurePreset": "dev", "output": { "outputOnFailure": true } },
    { "name": "debug", "configurePreset": "debug", "output": { "outputOnFailure": true } }
  ]
}
```

---

## 7. The `.gdextension` file: `project/bin/unproven.gdextension`
```ini
[configuration]
entry_symbol = "unproven_library_init"
compatibility_minimum = "4.6"
reloadable = true

[libraries]
windows.debug.x86_64   = "res://bin/windows/unproven.windows.template_debug.x86_64.dll"
windows.release.x86_64 = "res://bin/windows/unproven.windows.template_release.x86_64.dll"
linux.debug.x86_64     = "res://bin/linux/unproven.linux.template_debug.x86_64.so"
linux.release.x86_64   = "res://bin/linux/unproven.linux.template_release.x86_64.so"
```
* The editor and debug runs load `*.debug.*`. Exported release games load `*.release.*`.
* `reloadable = true` lets you rebuild while the Godot **editor** is open. Godot loads a copy of the DLL, so the original isn't locked. **Stop the running game** before rebuilding, though.

---

## 8. Starter C++ code

> **Jolt rule:** in every `.cpp` that touches Jolt, `#include <Jolt/Jolt.h>` must be the **first** include.
> **Layering rule:** nothing under `src/core/` may include `godot_cpp/...`.

### `src/core/physics/jolt_runtime.h`
```cpp
#pragma once

namespace unp::physics {

// Process-wide Jolt setup. Call init() once before creating any PhysicsWorld,
// shutdown() after the last one is destroyed.
class JoltRuntime {
public:
	using LogFn = void (*)(const char *message);

	static void set_log_function(LogFn fn); // optional; defaults to stderr
	static void init();
	static void shutdown();
	static bool is_initialized();
};

} // namespace unp::physics
```

### `src/core/physics/jolt_runtime.cpp`
```cpp
#include <Jolt/Jolt.h>

#include "core/physics/jolt_runtime.h"

#include <Jolt/Core/Factory.h>
#include <Jolt/Core/IssueReporting.h>
#include <Jolt/RegisterTypes.h>

#include <cstdarg>
#include <cstdio>

namespace unp::physics {

namespace {
JoltRuntime::LogFn g_log = nullptr;
bool g_initialized = false;

void emit(const char *msg) {
	if (g_log) {
		g_log(msg);
	} else {
		std::fprintf(stderr, "%s\n", msg);
	}
}

void trace_impl(const char *fmt, ...) {
	char buffer[1024];
	va_list args;
	va_start(args, fmt);
	std::vsnprintf(buffer, sizeof(buffer), fmt, args);
	va_end(args);
	char line[1100];
	std::snprintf(line, sizeof(line), "[Jolt] %s", buffer);
	emit(line);
}

#ifdef JPH_ENABLE_ASSERTS
bool assert_failed_impl(const char *expr, const char *msg, const char *file, JPH::uint line_no) {
	char line[1024];
	std::snprintf(line, sizeof(line), "[Jolt ASSERT] %s:%u: (%s) %s", file, line_no, expr, msg ? msg : "");
	emit(line);
	return false; // false = log and continue; true = trigger a debugger breakpoint
}
#endif
} // namespace

void JoltRuntime::set_log_function(LogFn fn) { g_log = fn; }

void JoltRuntime::init() {
	if (g_initialized) {
		return;
	}
	JPH::RegisterDefaultAllocator();
	JPH::Trace = trace_impl;
	JPH_IF_ENABLE_ASSERTS(JPH::AssertFailed = assert_failed_impl;)
	JPH::Factory::sInstance = new JPH::Factory();
	JPH::RegisterTypes(); // aborts if your build's defines don't match the library's
	g_initialized = true;
}

void JoltRuntime::shutdown() {
	if (!g_initialized) {
		return;
	}
	JPH::UnregisterTypes();
	delete JPH::Factory::sInstance;
	JPH::Factory::sInstance = nullptr;
	g_initialized = false;
}

bool JoltRuntime::is_initialized() { return g_initialized; }

} // namespace unp::physics
```

### `src/core/physics/layers.h`
```cpp
#pragma once
#include <Jolt/Jolt.h>

#include <Jolt/Physics/Collision/BroadPhase/BroadPhaseLayer.h>
#include <Jolt/Physics/Collision/ObjectLayer.h>

// Collision layers. Extend later: STRUCTURE, DEBRIS, CHARACTER, TERRAIN, SENSOR…
namespace unp::physics {

namespace Layers {
inline constexpr JPH::ObjectLayer NON_MOVING = 0;
inline constexpr JPH::ObjectLayer MOVING = 1;
inline constexpr JPH::ObjectLayer COUNT = 2;
} // namespace Layers

namespace BroadPhaseLayers {
inline constexpr JPH::BroadPhaseLayer NON_MOVING(0);
inline constexpr JPH::BroadPhaseLayer MOVING(1);
inline constexpr JPH::uint COUNT = 2;
} // namespace BroadPhaseLayers

class BPLayerInterface final : public JPH::BroadPhaseLayerInterface {
public:
	BPLayerInterface() {
		m_map[Layers::NON_MOVING] = BroadPhaseLayers::NON_MOVING;
		m_map[Layers::MOVING] = BroadPhaseLayers::MOVING;
	}
	JPH::uint GetNumBroadPhaseLayers() const override { return BroadPhaseLayers::COUNT; }
	JPH::BroadPhaseLayer GetBroadPhaseLayer(JPH::ObjectLayer layer) const override {
		JPH_ASSERT(layer < Layers::COUNT);
		return m_map[layer];
	}
#if defined(JPH_EXTERNAL_PROFILE) || defined(JPH_PROFILE_ENABLED)
	const char *GetBroadPhaseLayerName(JPH::BroadPhaseLayer layer) const override {
		switch ((JPH::BroadPhaseLayer::Type)layer) {
			case 0: return "NON_MOVING";
			case 1: return "MOVING";
			default: return "UNKNOWN";
		}
	}
#endif
private:
	JPH::BroadPhaseLayer m_map[Layers::COUNT];
};

class ObjectVsBroadPhaseFilter final : public JPH::ObjectVsBroadPhaseLayerFilter {
public:
	bool ShouldCollide(JPH::ObjectLayer layer, JPH::BroadPhaseLayer bp) const override {
		switch (layer) {
			case Layers::NON_MOVING: return bp == BroadPhaseLayers::MOVING;
			case Layers::MOVING: return true;
			default: return false;
		}
	}
};

class ObjectPairFilter final : public JPH::ObjectLayerPairFilter {
public:
	bool ShouldCollide(JPH::ObjectLayer a, JPH::ObjectLayer b) const override {
		switch (a) {
			case Layers::NON_MOVING: return b == Layers::MOVING;
			case Layers::MOVING: return true;
			default: return false;
		}
	}
};

} // namespace unp::physics
```

### `src/core/physics/physics_world.h`
```cpp
#pragma once
#include <Jolt/Jolt.h>

#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Physics/PhysicsSystem.h>

#include "core/physics/layers.h"

#include <cstddef>
#include <memory>

namespace unp::physics {

struct WorldSettings {
	JPH::uint max_bodies = 65536;
	JPH::uint body_mutexes = 0; // 0 = Jolt picks
	JPH::uint max_body_pairs = 65536;
	JPH::uint max_contact_constraints = 32768;
	int collision_steps = 1; // raise for stiffer stacks at 60 Hz
	std::size_t temp_allocator_bytes = 32 * 1024 * 1024;
};

// One simulation world. Owns its Jolt PhysicsSystem, job system and temp allocator.
// Later: structures, constraints, contact listeners and queries hang off this.
class PhysicsWorld {
public:
	explicit PhysicsWorld(const WorldSettings &settings = {});
	~PhysicsWorld();
	PhysicsWorld(const PhysicsWorld &) = delete;
	PhysicsWorld &operator=(const PhysicsWorld &) = delete;

	JPH::BodyID create_static_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents);
	JPH::BodyID create_dynamic_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents);
	void remove_body(const JPH::BodyID &id);
	void optimize_broad_phase();

	void step(float dt);

	JPH::RVec3 get_position(const JPH::BodyID &id) const;
	JPH::Quat get_rotation(const JPH::BodyID &id) const;
	JPH::uint get_body_count() const;

	JPH::PhysicsSystem &system() { return *m_system; }

private:
	WorldSettings m_settings;
	// Filters must outlive m_system (members destroy in reverse order).
	BPLayerInterface m_bp_layers;
	ObjectVsBroadPhaseFilter m_obj_vs_bp;
	ObjectPairFilter m_obj_pair;
	std::unique_ptr<JPH::TempAllocatorImpl> m_temp;
	std::unique_ptr<JPH::JobSystemThreadPool> m_jobs;
	std::unique_ptr<JPH::PhysicsSystem> m_system;
};

} // namespace unp::physics
```

### `src/core/physics/physics_world.cpp`
```cpp
#include <Jolt/Jolt.h>

#include "core/physics/physics_world.h"

#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>

#include <algorithm>
#include <thread>

namespace unp::physics {

PhysicsWorld::PhysicsWorld(const WorldSettings &settings) :
		m_settings(settings) {
	m_temp = std::make_unique<JPH::TempAllocatorImpl>(settings.temp_allocator_bytes);
	const int threads = std::max(1, int(std::thread::hardware_concurrency()) - 1);
	m_jobs = std::make_unique<JPH::JobSystemThreadPool>(JPH::cMaxPhysicsJobs, JPH::cMaxPhysicsBarriers, threads);
	m_system = std::make_unique<JPH::PhysicsSystem>();
	m_system->Init(settings.max_bodies, settings.body_mutexes, settings.max_body_pairs,
			settings.max_contact_constraints, m_bp_layers, m_obj_vs_bp, m_obj_pair);
}

PhysicsWorld::~PhysicsWorld() {
	JPH::BodyIDVector ids;
	m_system->GetBodies(ids);
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	for (const JPH::BodyID &id : ids) {
		if (bi.IsAdded(id)) {
			bi.RemoveBody(id);
		}
		bi.DestroyBody(id);
	}
}

JPH::BodyID PhysicsWorld::create_static_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents) {
	JPH::BodyCreationSettings bcs(new JPH::BoxShape(half_extents), position, JPH::Quat::sIdentity(),
			JPH::EMotionType::Static, Layers::NON_MOVING);
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::DontActivate);
}

JPH::BodyID PhysicsWorld::create_dynamic_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents) {
	JPH::BodyCreationSettings bcs(new JPH::BoxShape(half_extents), position, JPH::Quat::sIdentity(),
			JPH::EMotionType::Dynamic, Layers::MOVING);
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::Activate);
}

void PhysicsWorld::remove_body(const JPH::BodyID &id) {
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	bi.RemoveBody(id);
	bi.DestroyBody(id);
}

void PhysicsWorld::optimize_broad_phase() { m_system->OptimizeBroadPhase(); }

void PhysicsWorld::step(float dt) {
	m_system->Update(dt, m_settings.collision_steps, m_temp.get(), m_jobs.get());
}

JPH::RVec3 PhysicsWorld::get_position(const JPH::BodyID &id) const {
	return m_system->GetBodyInterface().GetPosition(id);
}

JPH::Quat PhysicsWorld::get_rotation(const JPH::BodyID &id) const {
	return m_system->GetBodyInterface().GetRotation(id);
}

JPH::uint PhysicsWorld::get_body_count() const { return m_system->GetNumBodies(); }

} // namespace unp::physics
```

### `src/gdext/convert.h`
```cpp
#pragma once
// Include only from .cpp files that already included <Jolt/Jolt.h> first.
#include <Jolt/Jolt.h>

#include <godot_cpp/variant/quaternion.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace unp::gdext {

inline godot::Vector3 to_godot(JPH::RVec3Arg v) {
	return godot::Vector3((real_t)v.GetX(), (real_t)v.GetY(), (real_t)v.GetZ());
}
inline godot::Quaternion to_godot(JPH::QuatArg q) {
	return godot::Quaternion(q.GetX(), q.GetY(), q.GetZ(), q.GetW());
}
inline JPH::Vec3 to_jolt_vec3(const godot::Vector3 &v) { return JPH::Vec3(v.x, v.y, v.z); }
inline JPH::RVec3 to_jolt_rvec3(const godot::Vector3 &v) { return JPH::RVec3(v.x, v.y, v.z); }

} // namespace unp::gdext
```

### `src/gdext/nodes/unp_physics_world.h`
```cpp
#pragma once
// No Jolt here on purpose: Godot-facing headers stay light (pimpl).
#include <godot_cpp/classes/node3d.hpp>

#include <memory>

namespace unp::physics {
class PhysicsWorld;
}

namespace unp::gdext {
using namespace godot;

// Scene node that owns one C++ Jolt world and steps it on Godot's physics tick.
class UnpPhysicsWorld : public Node3D {
	GDCLASS(UnpPhysicsWorld, Node3D)

public:
	UnpPhysicsWorld();
	~UnpPhysicsWorld() override;

	void _ready() override;
	void _physics_process(double delta) override;

	// --- API bound to GDScript (test/bootstrap level; real game API comes later) ---
	void create_ground(const Vector3 &half_extents);
	int64_t spawn_box(const Vector3 &position, const Vector3 &half_extents);
	Transform3D get_body_transform(int64_t body_id) const;
	int get_body_count() const;

protected:
	static void _bind_methods();

private:
	void ensure_world();
	std::unique_ptr<unp::physics::PhysicsWorld> m_world;
};

} // namespace unp::gdext
```

### `src/gdext/nodes/unp_physics_world.cpp`
```cpp
#include <Jolt/Jolt.h> // must be first

#include "gdext/nodes/unp_physics_world.h"

#include "core/physics/physics_world.h"
#include "gdext/convert.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/core/class_db.hpp>

namespace unp::gdext {

UnpPhysicsWorld::UnpPhysicsWorld() = default;
UnpPhysicsWorld::~UnpPhysicsWorld() = default; // defined here: PhysicsWorld is complete

void UnpPhysicsWorld::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create_ground", "half_extents"), &UnpPhysicsWorld::create_ground);
	ClassDB::bind_method(D_METHOD("spawn_box", "position", "half_extents"), &UnpPhysicsWorld::spawn_box);
	ClassDB::bind_method(D_METHOD("get_body_transform", "body_id"), &UnpPhysicsWorld::get_body_transform);
	ClassDB::bind_method(D_METHOD("get_body_count"), &UnpPhysicsWorld::get_body_count);
}

void UnpPhysicsWorld::ensure_world() {
	if (!m_world) {
		m_world = std::make_unique<unp::physics::PhysicsWorld>();
	}
}

void UnpPhysicsWorld::_ready() {
	if (Engine::get_singleton()->is_editor_hint()) {
		return; // never simulate inside the editor
	}
	ensure_world();
}

void UnpPhysicsWorld::_physics_process(double delta) {
	if (m_world) {
		m_world->step((float)delta);
	}
}

void UnpPhysicsWorld::create_ground(const Vector3 &half_extents) {
	ensure_world();
	m_world->create_static_box(JPH::RVec3(0, -half_extents.y, 0), to_jolt_vec3(half_extents));
	m_world->optimize_broad_phase();
}

int64_t UnpPhysicsWorld::spawn_box(const Vector3 &position, const Vector3 &half_extents) {
	ensure_world();
	const JPH::BodyID id = m_world->create_dynamic_box(to_jolt_rvec3(position), to_jolt_vec3(half_extents));
	return id.IsInvalid() ? -1 : (int64_t)id.GetIndexAndSequenceNumber();
}

Transform3D UnpPhysicsWorld::get_body_transform(int64_t body_id) const {
	if (!m_world || body_id < 0) {
		return Transform3D();
	}
	const JPH::BodyID id((JPH::uint32)body_id);
	return Transform3D(Basis(to_godot(m_world->get_rotation(id))), to_godot(m_world->get_position(id)));
}

int UnpPhysicsWorld::get_body_count() const {
	return m_world ? (int)m_world->get_body_count() : 0;
}

} // namespace unp::gdext
```

### `src/gdext/register_types.h`
```cpp
#pragma once
#include <godot_cpp/core/class_db.hpp>

void initialize_unproven(godot::ModuleInitializationLevel level);
void uninitialize_unproven(godot::ModuleInitializationLevel level);
```

### `src/gdext/register_types.cpp`
```cpp
#include "gdext/register_types.h"

#include "core/physics/jolt_runtime.h"
#include "gdext/nodes/unp_physics_world.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

using namespace godot;

static void unp_log(const char *message) {
	UtilityFunctions::print(String(message));
}

void initialize_unproven(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	unp::physics::JoltRuntime::set_log_function(unp_log);
	unp::physics::JoltRuntime::init();

	GDREGISTER_CLASS(unp::gdext::UnpPhysicsWorld);
	// Later: GDREGISTER_CLASS(UnpStructure), (UnpWorldChunk), (UnpBuildTool), (UnpPartDefinition)…

	UtilityFunctions::print("[unproven] extension loaded");
}

void uninitialize_unproven(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	unp::physics::JoltRuntime::shutdown();
}

extern "C" {
GDExtensionBool GDE_EXPORT unproven_library_init(GDExtensionInterfaceGetProcAddress get_proc_address,
		const GDExtensionClassLibraryPtr library, GDExtensionInitialization *initialization) {
	GDExtensionBinding::InitObject init_obj(get_proc_address, library, initialization);
	init_obj.register_initializer(initialize_unproven);
	init_obj.register_terminator(uninitialize_unproven);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
```
> If `register_types.cpp` doesn't compile after a godot-cpp upgrade, diff it against `src/register_types.cpp` in **godot-cpp-template**. The entry-point boilerplate is the only part that changes between godot-cpp versions.

### `tests/test_main.cpp`
```cpp
#define DOCTEST_CONFIG_IMPLEMENT
#include <doctest/doctest.h>

#include "core/physics/jolt_runtime.h"

int main(int argc, char **argv) {
	unp::physics::JoltRuntime::init();
	doctest::Context context(argc, argv);
	const int result = context.run();
	unp::physics::JoltRuntime::shutdown();
	return result;
}
```

### `tests/test_physics_world.cpp`
```cpp
#include <Jolt/Jolt.h>

#include <doctest/doctest.h>

#include "core/physics/physics_world.h"

TEST_CASE("a dynamic box falls and comes to rest on the ground") {
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50)); // top surface at y = 0
	const JPH::BodyID box = world.create_dynamic_box(JPH::RVec3(0, 5, 0), JPH::Vec3(0.5f, 0.5f, 0.5f));
	world.optimize_broad_phase();

	for (int i = 0; i < 300; ++i) {
		world.step(1.0f / 60.0f);
	}

	const double y = (double)world.get_position(box).GetY();
	CHECK(y > 0.4);
	CHECK(y < 0.6);
	CHECK(world.get_body_count() == 2);
}
```

---

## 9. Godot-side starter files (GDScript = flow and UI only)

### `project/autoload/game.gd`
Register it in **Project Settings → Globals → Autoload** with Path `res://autoload/game.gd` and Name `Game`.
```gdscript
extends Node
## Global game flow. Owns *which screen is active*, never simulation.

enum State { BOOT, MAIN_MENU, LOADING, IN_GAME, PAUSED }

const SCENE_MAIN_MENU := "res://scenes/menus/main_menu.tscn"
const SCENE_WORLD := "res://scenes/world/world.tscn"   # created in a later project

var state: State = State.BOOT


func goto_main_menu() -> void:
	state = State.MAIN_MENU
	get_tree().change_scene_to_file.call_deferred(SCENE_MAIN_MENU)


func start_new_game() -> void:
	state = State.LOADING
	get_tree().change_scene_to_file.call_deferred(SCENE_WORLD)
```

### `project/scenes/main/boot.gd`
Create **`boot.tscn`** with a root `Node` named `Boot` and attach this script. Set it as **Project Settings → Application → Run → Main Scene**.
```gdscript
extends Node
## First scene. Verifies the C++ extension loaded, then hands off to the menu.

func _ready() -> void:
	if not ClassDB.class_exists("UnpPhysicsWorld"):
		push_error("unproven GDExtension not loaded. Build the C++ first (tools/build.ps1).")
		get_tree().quit(1)
		return
	Game.goto_main_menu()
```

### `project/scenes/menus/main_menu.tscn` (stub)
Root `Control` (Full Rect) → `VBoxContainer` (centered) → `Button` "New Game", `Button` "Physics Test", `Button` "Quit". Attach:
```gdscript
extends Control

func _on_new_game_pressed() -> void:
	Game.start_new_game()

func _on_physics_test_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/tests/physics_smoke_test.tscn")

func _on_quit_pressed() -> void:
	get_tree().quit()
```
(Connect each button's `pressed` signal to its function in the Node → Signals panel.)

### `project/scenes/tests/physics_smoke_test.gd`
```gdscript
extends Node3D
## Visual + automated smoke test for the C++ Jolt world.
## Per-frame syncing from GDScript is fine for a test. Real rendering sync moves to C++ later.

@onready var world: UnpPhysicsWorld = $UnpPhysicsWorld

var _ids: Array[int] = []
var _meshes: Array[MeshInstance3D] = []
var _frames := 0


func _ready() -> void:
	$Camera3D.look_at_from_position(Vector3(0, 6, 14), Vector3(0, 2, 0))
	$Sun.rotation_degrees = Vector3(-50, 30, 0)

	world.create_ground(Vector3(50, 1, 50))
	for i in 10:
		var id := world.spawn_box(Vector3(randf_range(-0.2, 0.2), 2.0 + i * 1.5, 0), Vector3(0.5, 0.5, 0.5))
		_ids.append(id)
		var mesh := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		mesh.mesh = box
		add_child(mesh)
		_meshes.append(mesh)


func _process(_delta: float) -> void:
	for i in _ids.size():
		_meshes[i].global_transform = world.get_body_transform(_ids[i])


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames == 300 and "--smoke-test" in OS.get_cmdline_user_args():
		var y := world.get_body_transform(_ids[0]).origin.y
		var ok := y > 0.3 and y < 0.7
		print("SMOKE TEST %s (bottom box y=%.3f, bodies=%d)" % ["PASS" if ok else "FAIL", y, world.get_body_count()])
		get_tree().quit(0 if ok else 1)
```

### `project/scenes/tests/physics_smoke_test.tscn`
Save this as text, or build the same tree in the editor: `Node3D` (script) → `UnpPhysicsWorld`, `Ground` (MeshInstance3D with a 100×100 PlaneMesh), `Camera3D`, `Sun` (DirectionalLight3D).
```
[gd_scene format=3]

[ext_resource type="Script" path="res://scenes/tests/physics_smoke_test.gd" id="1"]

[sub_resource type="PlaneMesh" id="PlaneMesh_ground"]
size = Vector2(100, 100)

[node name="PhysicsSmokeTest" type="Node3D"]
script = ExtResource("1")

[node name="UnpPhysicsWorld" type="UnpPhysicsWorld" parent="."]

[node name="Ground" type="MeshInstance3D" parent="."]
mesh = SubResource("PlaneMesh_ground")

[node name="Camera3D" type="Camera3D" parent="."]

[node name="Sun" type="DirectionalLight3D" parent="."]
```

---

## 10. Terminal scripts (also what CI will run)

### `tools/build.ps1`
```powershell
param([ValidateSet('dev','debug','release')][string]$Preset = 'dev')
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

# Load the MSVC environment if this isn't already a Developer shell
if (-not (Get-Command cl -ErrorAction SilentlyContinue)) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (-not $vs) { throw 'MSVC not found. Install "Desktop development with C++" in Visual Studio Installer.' }
    & "$vs\Common7\Tools\Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation | Out-Null
}

cmake --preset $Preset;            if ($LASTEXITCODE) { exit $LASTEXITCODE }
cmake --build --preset $Preset;    if ($LASTEXITCODE) { exit $LASTEXITCODE }
Write-Host "Built preset '$Preset' -> project\bin\windows" -ForegroundColor Green
```

### `tools/run_tests.ps1`
```powershell
param([ValidateSet('dev','debug')][string]$Preset = 'dev')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')

& "$PSScriptRoot\build.ps1" -Preset $Preset;  if ($LASTEXITCODE) { exit $LASTEXITCODE }

Write-Host '== C++ unit tests (no Godot) ==' -ForegroundColor Cyan
Set-Location $root
ctest --preset $Preset;  if ($LASTEXITCODE) { exit $LASTEXITCODE }

Write-Host '== Godot headless smoke test ==' -ForegroundColor Cyan
# First run on a fresh clone: let the editor import assets / build its caches.
# (Not `--import`: Godot 4.6.1 crashes on exit in that mode when a GDExtension class is registered.)
if (-not (Test-Path "$root\project\.godot")) {
    & $env:GODOT4_CONSOLE --headless --path "$root\project" --editor --quit-after 300 | Out-Null
}
& $env:GODOT4_CONSOLE --headless --path "$root\project" 'res://scenes/tests/physics_smoke_test.tscn' -- --smoke-test
exit $LASTEXITCODE
```
> `ctest --preset` finds its build folder from `CMakePresets.json`, so it must run from the repo root.

---

## 11. VS Code: is it worth it? **Yes**, and here's how to set it up

### Verdict
| Need | VS Code | Notes |
|---|---|---|
| C++ editing, IntelliSense, CMake presets, build, unit tests | ✅ Very good (CMake Tools + C/C++) | Uses the MSVC you installed in VS 2026 |
| Debugging your C++ *inside Godot* (breakpoints in the DLL) | ✅ Good (`cppvsdbg` launches Godot) | VS 2026 has the stronger debugger (data breakpoints, Hot Reload). Open the same folder in VS 2026 ("Open Folder" reads `CMakePresets.json`) when you need it. Nothing else changes |
| GDScript editing, completion, go-to-definition | ✅ Good with **godot-tools** | Needs the Godot editor running (it serves the language server on port 6005) |
| GDScript debugging | ✅ godot-tools debugger | Or just use Godot's own debugger |
| One window for C++ + GDScript + git + terminal | ✅ This is the main reason to use it | |
| Scene and visual editing | ❌ | Always done in the Godot editor. VS Code doesn't replace it |

**Daily setup:** Godot editor (scenes, running the game) + VS Code (all code). VS 2026 is there for heavy debugging and profiling sessions.

### 11.1 Install extensions
```powershell
code --install-extension ms-vscode.cpptools; code --install-extension ms-vscode.cmake-tools; code --install-extension geequlim.godot-tools; code --install-extension EditorConfig.EditorConfig
```
(Don't install `clangd` alongside `cpptools`. They fight over IntelliSense.)

### 11.2 `.vscode/extensions.json`
```json
{
  "recommendations": [
    "ms-vscode.cpptools",
    "ms-vscode.cmake-tools",
    "geequlim.godot-tools",
    "EditorConfig.EditorConfig"
  ]
}
```

### 11.3 `.vscode/settings.json`
```json
{
  "cmake.useCMakePresets": "always",
  "cmake.configureOnOpen": true,
  "cmake.buildBeforeRun": true,
  "C_Cpp.default.configurationProvider": "ms-vscode.cmake-tools",
  "C_Cpp.intelliSenseEngine": "default",

  "godotTools.editorPath.godot4": "C:\\Tools\\Godot\\Godot_v4.6.1-stable_win64.exe",
  "godotTools.lsp.serverPort": 6005,

  "files.associations": { "*.gdextension": "ini", "*.tscn": "ini", "*.tres": "ini" },
  "files.exclude": { "**/.godot": true, "build": true },
  "search.exclude": { "extern/**": true, "build/**": true },
  "files.watcherExclude": { "**/build/**": true, "**/.godot/**": true, "**/extern/**": true }
}
```

### 11.4 `.vscode/tasks.json`
```json
{
  "version": "2.0.0",
  "tasks": [
    {
      "label": "CMake: build",
      "type": "cmake",
      "command": "build",
      "group": { "kind": "build", "isDefault": true },
      "problemMatcher": ["$msCompile"]
    },
    {
      "label": "CMake: unit tests",
      "type": "cmake",
      "command": "test",
      "group": "test"
    },
    {
      "label": "Full test (unit + Godot smoke)",
      "type": "shell",
      "command": "powershell -ExecutionPolicy Bypass -File ${workspaceFolder}/tools/run_tests.ps1",
      "group": "test",
      "problemMatcher": []
    }
  ]
}
```

### 11.5 `.vscode/launch.json`
```json
{
  "version": "0.2.0",
  "configurations": [
    {
      "name": "Game (C++ debugger)",
      "type": "cppvsdbg",
      "request": "launch",
      "program": "${env:GODOT4}",
      "args": ["--path", "${workspaceFolder}/project"],
      "cwd": "${workspaceFolder}/project",
      "console": "externalTerminal",
      "preLaunchTask": "CMake: build"
    },
    {
      "name": "Physics smoke test scene (C++ debugger)",
      "type": "cppvsdbg",
      "request": "launch",
      "program": "${env:GODOT4}",
      "args": ["--path", "${workspaceFolder}/project", "res://scenes/tests/physics_smoke_test.tscn"],
      "cwd": "${workspaceFolder}/project",
      "console": "externalTerminal",
      "preLaunchTask": "CMake: build"
    },
    {
      "name": "Godot editor (C++ debugger; for future editor tooling)",
      "type": "cppvsdbg",
      "request": "launch",
      "program": "${env:GODOT4}",
      "args": ["--path", "${workspaceFolder}/project", "--editor"],
      "cwd": "${workspaceFolder}/project",
      "console": "externalTerminal",
      "preLaunchTask": "CMake: build"
    },
    {
      "name": "Attach C++ debugger to running Godot",
      "type": "cppvsdbg",
      "request": "attach",
      "processId": "${command:pickProcess}"
    },
    {
      "name": "GDScript: launch game",
      "type": "godot",
      "request": "launch",
      "project": "${workspaceFolder}/project"
    }
  ]
}
```
> To debug **both** languages at once: start "GDScript: launch game", then run "Attach C++ debugger to running Godot" and pick the game process (not the editor).
> VS Code reads `${env:GODOT4}` when it starts, so **restart VS Code** after setting the variable in Step 1.3.

### 11.6 Make Godot open scripts in VS Code
In Godot: **Editor → Editor Settings → Text Editor → External**:
* **Use External Editor:** On
* **Exec Path:** `C:\Users\<you>\AppData\Local\Programs\Microsoft VS Code\Code.exe` (find it with `(Get-Command code).Source`, then swap `bin\code.cmd` for `Code.exe`)
* **Exec Flags:** `C:\Dev\Unproven --goto {file}:{line}:{col}`

Passing the repo root instead of `{project}` makes VS Code open the whole repo (C++ + GDScript), not just `project/`.

### 11.7 First open
1. `code C:\Dev\Unproven`
2. CMake Tools asks for a **configure preset** → pick **Dev**. It loads the VS 2026 x64 environment automatically.
3. Status bar → **Build** (or `Ctrl+Shift+B`).

---

## 12. First build, run and test (the checklist)

| # | Action | Expected result |
|---|---|---|
| 1 | `powershell -File tools\build.ps1` (or Build in VS Code) | First run takes a few minutes: godot-cpp generates bindings, then godot-cpp and Jolt compile. Ends with `project\bin\windows\unproven.windows.template_debug.x86_64.dll` |
| 2 | `ctest --preset dev` | `100% tests passed` |
| 3 | Open the project in Godot (`& $env:GODOT4 --path C:\Dev\Unproven\project --editor`) | Output panel shows `[unproven] extension loaded`. **Add Node** dialog lists `UnpPhysicsWorld` |
| 4 | Open `scenes/tests/physics_smoke_test.tscn` → **Run Current Scene** (F6) | Ten boxes drop and pile up on the ground |
| 5 | Press **F5** (runs `boot.tscn`) | Main menu appears. "Physics Test" opens the test scene |
| 6 | `powershell -File tools\run_tests.ps1` | Unit tests pass, then `SMOKE TEST PASS ...`, exit code 0 |
| 7 | In VS Code, set a breakpoint in `UnpPhysicsWorld::spawn_box` → F5 **Physics smoke test scene** | Breakpoint hits with locals visible |

Then commit:
```powershell
git add -A; git commit -m "Bootstrap: Godot 4.6 + godot-cpp 10 + Jolt 5.7 GDExtension, tests, VS Code"
```
Create an **empty private repo** at github.com/new named `Unproven` (no README or .gitignore), then:
```powershell
git remote add origin https://github.com/<you>/Unproven.git; git push -u origin main
```
Cloning on another machine:
```powershell
git clone --recurse-submodules https://github.com/<you>/Unproven.git
```

### Daily loop
1. Edit C++ in VS Code → `Ctrl+Shift+B`. The editor can stay open; **stop the running game first**.
2. Run from Godot (F5/F6), or from VS Code (F5) when you want C++ breakpoints.
3. Use the **`dev`** preset for playtesting. Switch to **`debug`** only to step through code or catch Jolt asserts.
4. Run `tools\run_tests.ps1` before every commit.

---

## 13. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `cl` not found / "No CMAKE_CXX_COMPILER could be found" | C++ workload missing (Step 1.2), or you ran CMake from a plain shell. Use `tools\build.ps1` or VS Code CMake Tools; both load the MSVC environment |
| `Could NOT find Python3` during configure | Install Python (Step 1.1) and turn off the Store aliases. Delete `build\` and reconfigure |
| `LNK2038: mismatch detected for 'RuntimeLibrary'` | MSVC runtime mismatch. Make sure `CMAKE_MSVC_RUNTIME_LIBRARY` is set **before** `add_subdirectory(extern/godot-cpp)` and that `USE_STATIC_MSVC_RUNTIME_LIBRARY` is ON. Delete `build\<preset>` and rebuild |
| Godot: "GDExtension requires a newer Godot" | `GODOTCPP_API_VERSION` / `compatibility_minimum` is higher than your Godot. Set both to your Godot's minor version |
| Godot: "Can't open dynamic library" | A path in `unproven.gdextension` doesn't match the DLL name in `project\bin\windows\`. Compare them exactly |
| Jolt "Version mismatch" / abort at startup | Code was compiled with different `JPH_*` defines than the library. Only set Jolt options through CMake (never `#define JPH_...` yourself) and keep `unp_core → Jolt` linked **PUBLIC** |
| `LNK1104: cannot open file ...dll` | The game (or a non-reloadable editor) holds the DLL. Stop the game. Keep `reloadable = true` |
| Many `D9025 overriding '/Zi' with '/Z7'` warnings | Harmless (debug-info flags from submodules) |
| Physics extremely slow | You're on the `debug` preset. Use `dev` |
| `godot --headless --import` crashes on exit (signal 11) on a fresh `.godot` cache | Godot 4.6.1 + godot-cpp 10 quirk: an *empty* extension class reproduces it, so the cause isn't your code. The normal editor, a headless editor (`--editor --quit-after N`) and the game are unaffected. Use `--headless --editor --quit-after 300` to pre-import (already in `run_tests.ps1`). Check again after Godot updates |
| VS installer finished but `vswhere -requires ...VC.Tools...` finds nothing | The install was incomplete (usually error 1618 from a parallel installer). Rerun the Step 1.2 modify command on its own |
| VS Code GDScript completion missing | The Godot editor must be open on this project (it serves the LSP on port 6005) |

---

## 14. Where the future projects plug in

### 14.1 Responsibility split
| System | C++ `src/core` | C++ `src/gdext` | Godot / GDScript |
|---|---|---|---|
| Physics world | Jolt world, layers, step listeners, queries (raycast/shape cast) | `UnpPhysicsWorld` node, bound query API | — |
| **Building** | Part definitions → bodies/shapes; structure graph; joints = Jolt constraints; stress solver; breakage; welding/merging into compound shapes | `UnpStructure` node; `UnpPartDefinition` **Resource** (designers tune in the inspector, saved as `.tres` in `project/data/`) | Part catalog UI, hotbar |
| **Generative world** | Noise, chunk generation (on worker threads), Jolt `HeightFieldShape`/`MeshShape` per chunk, streaming, later floating origin | `UnpWorldChunk` / `UnpWorldStreamer` nodes; mesh building to `ArrayMesh` | Seed/world-settings menu |
| **Player** | `JPH::CharacterVirtual` in *your* world, so it collides with structures | `UnpPlayerBody` node exposing move/jump | Input map, camera rig, animation |
| **Basic editor** | Placement validation, snapping math, undo/redo commands, blueprint serialization | `UnpBuildTool` (raycast → ghost → place) | Build-mode UI, gizmo visuals; `project/addons/` for in-editor tooling |
| Rendering of many parts | — | Sync transforms in C++ to `MultiMeshInstance3D` / `RenderingServer` (never per-body GDScript) | Materials, lighting, VFX |
| Save/load | Binary serialization of world + structures (versioned) | `UnpSaveSystem` singleton | Save/load menus |
| Debug | Jolt `DebugRenderer` (compiled in non-shipping builds) | `UnpDebugDraw` → `ImmediateMesh` | Debug overlay toggle (F3) |

### 14.2 Scene flow
```
boot.tscn ──► main_menu.tscn ──► (New / Load) ──► loading.tscn ──► world.tscn
                  ▲    ├─ settings.tscn (overlay)                      │
                  │    └─ physics_smoke_test.tscn (dev only)           │
                  └──────────────── pause_menu.tscn (overlay) ◄────────┘
```

### 14.3 Planned `world.tscn`
```
World (Node3D, world.gd: thin glue only)
├─ UnpPhysicsWorld        C++: authoritative simulation (fixed 60 Hz)
├─ UnpWorldStreamer       C++: generative terrain chunks                 [world-gen project]
├─ Structures (Node3D)   C++: UnpStructure instances + MultiMesh render  [physics/editor projects]
├─ Player                C++: UnpPlayerBody (CharacterVirtual) + camera  [player project]
├─ UnpBuildTool           C++ logic + GDScript UI                         [editor project]
├─ Environment           WorldEnvironment, DirectionalLight3D (Godot)
└─ UI (CanvasLayer)      HUD, build menu, pause (GDScript)
```

### 14.4 Frame data flow
```
Input (Godot) ─► commands queue (C++) ─► fixed step: Jolt Update + structure solver (C++, job threads)
            ─► C++ writes transforms to MultiMesh/RenderingServer ─► signals/stats ─► HUD (GDScript)
```

### 14.5 Conventions to keep from day one
* Prefix bound classes with `Unp`. Use namespaces `unp::physics`, `unp::building`, `unp::worldgen`, `unp::sim`, `unp::gdext`.
* `src/core` never includes Godot. Every new core feature gets a doctest in `tests/`.
* Positions are `JPH::RVec3`. Simulation runs on a fixed tick. Rendering interpolates.
* Tunable data lives in Godot Resources (`.tres`), so you don't recompile to tweak.
* Record each significant decision as a short file in `docs/decisions/` (for example `0001-own-jolt-world.md`).
* **Later:** add GitHub Actions (`windows-latest`: checkout with submodules → `tools/build.ps1 -Preset dev` → `ctest`) once the repo is on GitHub.
