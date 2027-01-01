cmake_minimum_required(VERSION 3.25)
project(Unproven VERSION 0.3.18 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)        # for the Linux and macOS libraries

# ONE MSVC C runtime for every target (godot-cpp, Jolt, ours). Must be set
# BEFORE add_subdirectory(godot-cpp): godot-cpp only sets it if it's unset.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
# Debug info embedded in .obj (/Z7): avoids PDB-locking with parallel Ninja builds.
set(CMAKE_MSVC_DEBUG_INFORMATION_FORMAT "Embedded")

set(UNP_GODOT_PROJECT_DIR "${CMAKE_SOURCE_DIR}/project")
option(UNP_BUILD_TESTS       "Build C++ unit tests"                    ON)
option(UNP_DOUBLE_PRECISION  "Jolt stores positions as doubles (worlds are 1,000 km wide)" ON)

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
if(NOT MSVC)
  set(CPP_RTTI_ENABLED             ON  CACHE BOOL "" FORCE)  # Drive derives from its vehicle classes: GCC and Clang need their type information to link
endif()
add_subdirectory(extern/JoltPhysics/Build ${CMAKE_BINARY_DIR}/jolt SYSTEM)

# ------------------------------------------------------------- shared settings
function(unp_configure_target t)
  set_target_properties(${t} PROPERTIES CXX_VISIBILITY_PRESET hidden)
  if(MSVC)
    target_compile_options(${t} PRIVATE /W4 /permissive- /utf-8 /Zc:__cplusplus /wd4324)  # 4324: padding from Jolt types
  else()
    target_compile_options(${t} PRIVATE -Wall -Wextra)
    # A world must come out the same on every machine. By default GCC and Clang merge a * b + c into
    # one step where the processor has it, which rounds differently.
    target_compile_options(${t} PRIVATE -ffp-contract=off)
  endif()
endfunction()

# ------------------------------------------------------------- unp_core (pure C++, no Godot)
file(GLOB_RECURSE UNP_CORE_SOURCES CONFIGURE_DEPENDS src/core/*.cpp src/core/*.h)
add_library(unp_core STATIC ${UNP_CORE_SOURCES})
target_include_directories(unp_core PUBLIC src)
target_link_libraries(unp_core PUBLIC Jolt)   # PUBLIC: Jolt's defines (JPH_DOUBLE_PRECISION...) propagate
target_compile_definitions(unp_core PRIVATE UNP_VERSION_STRING="${PROJECT_VERSION}")  # keep = project.godot version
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
