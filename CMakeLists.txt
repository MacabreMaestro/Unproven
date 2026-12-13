cmake_minimum_required(VERSION 3.25)
project(BuildGame VERSION 0.1.0 LANGUAGES CXX)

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

set(BG_GODOT_PROJECT_DIR "${CMAKE_SOURCE_DIR}/project")
option(BG_BUILD_TESTS       "Build C++ unit tests"                    ON)
option(BG_DOUBLE_PRECISION  "Jolt stores positions as doubles"        OFF)

# ------------------------------------------------------------- godot-cpp
set(GODOTCPP_API_VERSION "4.6" CACHE STRING "Oldest Godot version this extension supports")
add_subdirectory(extern/godot-cpp SYSTEM)

# ------------------------------------------------------------- Jolt
set(DOUBLE_PRECISION               ${BG_DOUBLE_PRECISION} CACHE BOOL "" FORCE)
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
function(bg_configure_target t)
  set_target_properties(${t} PROPERTIES CXX_VISIBILITY_PRESET hidden)
  if(MSVC)
    target_compile_options(${t} PRIVATE /W4 /permissive- /utf-8 /Zc:__cplusplus)
  else()
    target_compile_options(${t} PRIVATE -Wall -Wextra)
  endif()
endfunction()

# ------------------------------------------------------------- bg_core (pure C++, no Godot)
file(GLOB_RECURSE BG_CORE_SOURCES CONFIGURE_DEPENDS src/core/*.cpp src/core/*.h)
add_library(bg_core STATIC ${BG_CORE_SOURCES})
target_include_directories(bg_core PUBLIC src)
target_link_libraries(bg_core PUBLIC Jolt)   # PUBLIC: Jolt's defines (JPH_DOUBLE_PRECISION...) propagate
target_compile_definitions(bg_core PRIVATE BG_VERSION_STRING="${PROJECT_VERSION}")  # keep = project.godot version
bg_configure_target(bg_core)

# ------------------------------------------------------------- buildgame (the GDExtension DLL)
file(GLOB_RECURSE BG_GDEXT_SOURCES CONFIGURE_DEPENDS src/gdext/*.cpp src/gdext/*.h)
add_library(buildgame SHARED ${BG_GDEXT_SOURCES})
target_link_libraries(buildgame PRIVATE bg_core godot-cpp)
bg_configure_target(buildgame)

get_target_property(GODOTCPP_SUFFIX   godot::cpp GODOTCPP_SUFFIX)    # e.g. .windows.template_debug.x86_64
get_target_property(GODOTCPP_PLATFORM godot::cpp GODOTCPP_PLATFORM)  # e.g. windows
set(BG_BIN_DIR "${BG_GODOT_PROJECT_DIR}/bin/${GODOTCPP_PLATFORM}")
set_target_properties(buildgame PROPERTIES
  PREFIX ""
  OUTPUT_NAME "buildgame${GODOTCPP_SUFFIX}"
  RUNTIME_OUTPUT_DIRECTORY "$<1:${BG_BIN_DIR}>"   # $<1:> = no per-config subfolder
  LIBRARY_OUTPUT_DIRECTORY "$<1:${BG_BIN_DIR}>"
  PDB_OUTPUT_DIRECTORY     "$<1:${BG_BIN_DIR}>")
if(MSVC)
  target_link_options(buildgame PRIVATE /DEBUG:FULL /OPT:REF /OPT:ICF)  # PDB even in Release builds
endif()

# ------------------------------------------------------------- tests
if(BG_BUILD_TESTS)
  enable_testing()
  add_subdirectory(tests)
endif()
