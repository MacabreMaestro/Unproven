#pragma once
// Every sound of the game, computed from tones and noise (synth.h). How loud, how far and where
// they are heard is not decided here (project/scripts/audio/sound_book.gd).

#include "core/audio/synth.h"

#include <string_view>

namespace unp::audio {

struct Sound {
	const char *name;
	int variants; // so that footsteps and the like never sound the same twice
	bool loop;    // goes round without a seam
	Samples (*make)(Random &random, int variant);
};

// All of them, in a fixed order.
const std::vector<Sound> &sounds();
// Null if there is none of that name.
const Sound *find_sound(std::string_view name);
// One of a sound's variants, finished: no lower than -1..1, faded or closed.
Samples make_sound(const Sound &sound, int variant);

// The parts of the list (sounds_*.cpp).
void list_steps(std::vector<Sound> &out);
void list_nature(std::vector<Sound> &out);
void list_wildlife(std::vector<Sound> &out);
void list_machines(std::vector<Sound> &out);
void list_structures(std::vector<Sound> &out);
void list_interface(std::vector<Sound> &out);

} // namespace unp::audio
