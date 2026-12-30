// Buttons, switches and notices of the menus: short, dry and quiet, tuned to each other (A major).

#include "core/audio/sounds.h"

namespace unp::audio {

namespace {

// A click with a body: what a good key feels like.
void add_click(Samples &out, Random &random, float from, float hertz, float loud) {
	add_burst(out, random, from, hertz * 3.4f, hertz * 2.4f, 1.3f, 0.0002f, 0.0014f, 0.55f * loud);
	add_tone(out, from, hertz * 1.15f, hertz, 0.004f, 0.0006f, 0.0075f, 0.75f * loud);
	add_tone(out, from, hertz * 0.31f, hertz * 0.26f, 0.006f, 0.0010f, 0.0100f, 0.5f * loud);
}

// A soft bell: a tone, a little of its overtones.
void add_bell(Samples &out, float from, float hertz, float decay, float loud) {
	add_tone(out, from, hertz, hertz, 1.0f, 0.004f, decay, loud);
	add_tone(out, from, hertz * 2.0f, hertz * 2.0f, 1.0f, 0.003f, decay * 0.5f, loud * 0.22f);
	add_tone(out, from, hertz * 3.01f, hertz * 3.01f, 1.0f, 0.002f, decay * 0.25f, loud * 0.08f);
}

Samples done(Samples &out, float loudness, float window = 0.03f) {
	clear_lows(out, 90.0f);
	set_loudness(out, loudness, window);
	fade_out(out, 0.03f);
	return std::move(out);
}

Samples click(Random &random, int) {
	Samples out(count_of(0.12f));
	add_click(out, random, 0.0f, random.around(1050.0f, 0.03f), 1.0f);
	return done(out, 0.085f);
}
// Off to on goes up, on to off goes down.
Samples on(Random &random, int) {
	Samples out(count_of(0.16f));
	add_click(out, random, 0.0f, 880.0f, 0.7f);
	add_click(out, random, 0.034f, 1318.5f, 1.0f);
	return done(out, 0.08f);
}
Samples off(Random &random, int) {
	Samples out(count_of(0.16f));
	add_click(out, random, 0.0f, 1318.5f, 0.7f);
	add_click(out, random, 0.034f, 880.0f, 1.0f);
	return done(out, 0.08f);
}
// A slider passing a step, a list moving on.
Samples tick(Random &random, int) {
	Samples out(count_of(0.06f));
	add_burst(out, random, 0.0f, 3600.0f, 3000.0f, 1.6f, 0.0002f, 0.0012f, 0.6f);
	add_tone(out, 0.0f, 1760.0f, 1700.0f, 0.01f, 0.0005f, 0.0040f, 0.5f);
	return done(out, 0.04f);
}
// "Are you sure?"
Samples warn(Random &random, int) {
	Samples out(count_of(0.5f));
	add_click(out, random, 0.0f, 740.0f, 0.5f);
	add_bell(out, 0.004f, 440.0f, 0.06f, 0.8f);
	add_bell(out, 0.105f, 415.3f, 0.09f, 0.8f);
	return done(out, 0.08f, 0.06f);
}
Samples notice(Random &, int) {
	Samples out(count_of(0.9f));
	add_bell(out, 0.0f, 659.3f, 0.11f, 0.7f);
	add_bell(out, 0.085f, 880.0f, 0.16f, 0.8f);
	return done(out, 0.07f, 0.08f);
}
Samples chat(Random &, int) {
	Samples out(count_of(0.5f));
	add_bell(out, 0.0f, 1108.7f, 0.055f, 0.8f);
	add_bell(out, 0.055f, 1318.5f, 0.075f, 0.7f);
	return done(out, 0.06f, 0.05f);
}
// A camera: the blind opens, closes, and the film moves on.
Samples shutter(Random &random, int) {
	Samples out(count_of(0.4f));
	add_burst(out, random, 0.0f, 2600.0f, 1700.0f, 1.0f, 0.0003f, 0.0045f, 1.0f);
	add_tone(out, 0.0f, 420.0f, 260.0f, 0.01f, 0.001f, 0.012f, 0.6f);
	add_burst(out, random, 0.058f, 2100.0f, 1300.0f, 1.0f, 0.0003f, 0.0065f, 0.9f);
	add_tone(out, 0.058f, 330.0f, 210.0f, 0.01f, 0.001f, 0.016f, 0.6f);
	add_burst(out, random, 0.085f, 3400.0f, 4300.0f, 1.2f, 0.020f, 0.030f, 0.12f);
	return done(out, 0.10f);
}

} // namespace

void list_interface(std::vector<Sound> &out) {
	const Sound own[] = {
		{ "ui_click", 3, false, click }, { "ui_on", 1, false, on }, { "ui_off", 1, false, off }, { "ui_tick", 1, false, tick },
		{ "ui_warn", 1, false, warn }, { "ui_notice", 1, false, notice }, { "ui_chat", 1, false, chat }, { "ui_shutter", 1, false, shutter },
	};
	out.insert(out.end(), std::begin(own), std::end(own));
}

} // namespace unp::audio
