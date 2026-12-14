#pragma once

#include <string>

namespace sw {

// Core version, from CMakeLists.txt `project(... VERSION x.y.z)`.
// Keep it in sync with Godot's Project Settings → Application → Config → Version
// (boot.gd warns on mismatch).
const char *version();

// Jolt library version, e.g. "5.7.0".
std::string jolt_version();

// True when Jolt was built with DOUBLE_PRECISION (CMake option SW_DOUBLE_PRECISION).
bool is_double_precision();

} // namespace sw
