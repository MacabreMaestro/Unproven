#pragma once
// The game's sounds for GDScript (see core/audio/sounds.h): computed, not recorded. Static, and may
// be called from any thread.
#include <godot_cpp/classes/audio_stream_wav.hpp>
#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>

namespace unp::gdext {
using namespace godot;

class UnpSounds : public Object {
	GDCLASS(UnpSounds, Object)

public:
	static PackedStringArray get_names();
	static int get_variants(const String &name); // 0: there is no such sound
	static bool is_loop(const String &name);
	// One channel, 16 bits, 44,100 a second; loops go round by themselves.
	static Ref<AudioStreamWAV> make(const String &name, int variant);

protected:
	static void _bind_methods();
};

} // namespace unp::gdext
