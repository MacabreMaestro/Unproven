#include "gdext/resources/unp_sounds.h"

#include "core/audio/sounds.h"

#include <godot_cpp/core/class_db.hpp>

namespace unp::gdext {

void UnpSounds::_bind_methods() {
	ClassDB::bind_static_method("UnpSounds", D_METHOD("get_names"), &UnpSounds::get_names);
	ClassDB::bind_static_method("UnpSounds", D_METHOD("get_variants", "name"), &UnpSounds::get_variants);
	ClassDB::bind_static_method("UnpSounds", D_METHOD("is_loop", "name"), &UnpSounds::is_loop);
	ClassDB::bind_static_method("UnpSounds", D_METHOD("make", "name", "variant"), &UnpSounds::make);
}

PackedStringArray UnpSounds::get_names() {
	PackedStringArray out;
	for (const unp::audio::Sound &sound : unp::audio::sounds()) {
		out.push_back(sound.name);
	}
	return out;
}

int UnpSounds::get_variants(const String &name) {
	const unp::audio::Sound *sound = unp::audio::find_sound(name.utf8().get_data());
	return sound ? sound->variants : 0;
}

bool UnpSounds::is_loop(const String &name) {
	const unp::audio::Sound *sound = unp::audio::find_sound(name.utf8().get_data());
	return sound && sound->loop;
}

Ref<AudioStreamWAV> UnpSounds::make(const String &name, int variant) {
	const unp::audio::Sound *sound = unp::audio::find_sound(name.utf8().get_data());
	ERR_FAIL_NULL_V_MSG(sound, Ref<AudioStreamWAV>(), "UnpSounds: no sound is called " + name);
	ERR_FAIL_INDEX_V(variant, sound->variants, Ref<AudioStreamWAV>());
	const unp::audio::Samples samples = unp::audio::make_sound(*sound, variant);
	PackedByteArray data;
	data.resize(int64_t(samples.size()) * 2);
	uint8_t *to = data.ptrw();
	for (const float s : samples) {
		const int v = int(std::lround(std::clamp(s, -1.0f, 1.0f) * 32767.0f));
		*to++ = uint8_t(v & 0xFF);
		*to++ = uint8_t((v >> 8) & 0xFF);
	}
	Ref<AudioStreamWAV> out;
	out.instantiate();
	out->set_format(AudioStreamWAV::FORMAT_16_BITS);
	out->set_mix_rate(unp::audio::kRate);
	out->set_stereo(false);
	out->set_data(data);
	if (sound->loop) {
		out->set_loop_mode(AudioStreamWAV::LOOP_FORWARD);
		out->set_loop_begin(0);
		out->set_loop_end(int(samples.size()));
	}
	return out;
}

} // namespace unp::gdext
