#include "core/audio/sounds.h"

namespace unp::audio {

const std::vector<Sound> &sounds() {
	static const std::vector<Sound> all = [] {
		std::vector<Sound> out;
		list_steps(out);
		list_nature(out);
		list_wildlife(out);
		list_machines(out);
		list_structures(out);
		list_interface(out);
		return out;
	}();
	return all;
}

const Sound *find_sound(std::string_view name) {
	for (const Sound &sound : sounds()) {
		if (name == sound.name) {
			return &sound;
		}
	}
	return nullptr;
}

Samples make_sound(const Sound &sound, int variant) {
	std::uint64_t seed = 0xCBF29CE484222325ull; // from the name: adding a sound changes no other
	for (const char *c = sound.name; *c; ++c) {
		seed = (seed ^ std::uint64_t(std::uint8_t(*c))) * 0x100000001B3ull;
	}
	Random random(seed + std::uint64_t(variant) * 7919u);
	return sound.make(random, variant);
}

} // namespace unp::audio
