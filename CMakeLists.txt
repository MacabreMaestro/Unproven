cmake_minimum_required(VERSION 3.25)
project(Stormwright VERSION 0.1.1 LANGUAGES CXX)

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

set(SW_GODOT_PROJECT_DIR "${CMAKE_SOURCE_DIR}/project")
option(SW_BUILD_TESTS       "Build C++ unit tests"                    ON)
option(SW_DOUBLE_PRECISION  "Jolt stores positions as doubles"        OFF)

# ------------------------------------------------------------- godot-cpp
set(GODOTCPP_API_VERSION "4.6" CACHE STRING "Oldest Godot version this extension supports")
add_subdirectory(extern/godot-cpp SYSTEM)

# ------------------------------------------------------------- Jolt
set(DOUBLE_PRECISION               ${SW_DOUBLE_PRECISION} CACHE BOOL "" FORCE)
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
function(sw_configure_target t)
  set_target_properties(${t} PROPERTIES CXX_VISIBILITY_PRESET hidden)
  if(MSVC)
    target_compile_options(${t} PRIVATE /W4 /permissive- /utf-8 /Zc:__cplusplus)
  else()
    target_compile_options(${t} PRIVATE -Wall -Wextra)
  endif()
endfunction()

# ------------------------------------------------------------- sw_core (pure C++, no Godot)
file(GLOB_RECURSE SW_CORE_SOURCES CONFIGURE_DEPENDS src/core/*.cpp src/core/*.h)
add_library(sw_core STATIC ${SW_CORE_SOURCES})
target_include_directories(sw_core PUBLIC src)
target_link_libraries(sw_core PUBLIC Jolt)   # PUBLIC: Jolt's defines (JPH_DOUBLE_PRECISION...) propagate
target_compile_definitions(sw_core PRIVATE SW_VERSION_STRING="${PROJECT_VERSION}")  # keep = project.godot version
sw_configure_target(sw_core)

# ------------------------------------------------------------- stormwright (the GDExtension DLL)
file(GLOB_RECURSE SW_GDEXT_SOURCES CONFIGURE_DEPENDS src/gdext/*.cpp src/gdext/*.h)
add_library(stormwright SHARED ${SW_GDEXT_SOURCES})
target_link_libraries(stormwright PRIVATE sw_core godot-cpp)
sw_configure_target(stormwright)

get_target_property(GODOTCPP_SUFFIX   godot::cpp GODOTCPP_SUFFIX)    # e.g. .windows.template_debug.x86_64
get_target_property(GODOTCPP_PLATFORM godot::cpp GODOTCPP_PLATFORM)  # e.g. windows
set(SW_BIN_DIR "${SW_GODOT_PROJECT_DIR}/bin/${GODOTCPP_PLATFORM}")
set_target_properties(stormwright PROPERTIES
  PREFIX ""
  OUTPUT_NAME "stormwright${GODOTCPP_SUFFIX}"
  RUNTIME_OUTPUT_DIRECTORY "$<1:${SW_BIN_DIR}>"   # $<1:> = no per-config subfolder
  LIBRARY_OUTPUT_DIRECTORY "$<1:${SW_BIN_DIR}>"
  PDB_OUTPUT_DIRECTORY     "$<1:${SW_BIN_DIR}>")
if(MSVC)
  target_link_options(stormwright PRIVATE /DEBUG:FULL /OPT:REF /OPT:ICF)  # PDB even in Release builds
endif()

# ------------------------------------------------------------- tests
if(SW_BUILD_TESTS)
  enable_testing()
  add_subdirectory(tests)
endif()
