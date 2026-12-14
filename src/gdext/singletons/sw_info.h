#pragma once
#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/string.hpp>

namespace sw::gdext {
using namespace godot;

// Engine singleton "SWInfo": build/version info about the native side.
// GDScript: Engine.get_singleton("SWInfo").get_version()  (see GameInfo.native_info()).
// Pattern to copy for future engine-wide C++ services (save system, settings bridge, ...).
class SWInfo : public Object {
	GDCLASS(SWInfo, Object)

public:
	String get_version() const;
	String get_jolt_version() const;
	String get_build_type() const; // "debug" | "dev" | "release" (matches CMake presets)
	bool is_double_precision() const;

protected:
	static void _bind_methods();
};

} // namespace sw::gdext
