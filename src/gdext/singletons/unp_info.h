#pragma once
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/string.hpp>

namespace unp::gdext {
using namespace godot;

// Engine singleton "UnpInfo": build/version info about the native side.
// GDScript: Engine.get_singleton("UnpInfo").get_version()  (see GameInfo.native_info()).
// Pattern to copy for future engine-wide C++ services (save system, settings bridge, ...).
class UnpInfo : public Object {
	GDCLASS(UnpInfo, Object)

public:
	String get_version() const;
	String get_jolt_version() const;
	String get_build_type() const; // "debug" | "dev" | "release" (matches CMake presets)
	bool is_double_precision() const;
	// Windows only: puts a picture (RGB8) and its PNG file on the clipboard. `window`: the native handle of
	// the game's. False if it can't be done. See Pictures (project/scripts/core/pictures.gd).
	bool copy_picture(const Ref<Image> &image, const PackedByteArray &png, int64_t window) const;

protected:
	static void _bind_methods();
};

} // namespace unp::gdext
