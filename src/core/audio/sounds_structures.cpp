// Buildings and other things people put up: what they sound like when they fall, and while they are put together.

#include "core/audio/sounds.h"

namespace unp::audio {

namespace {

// Walls give way: a deep thud, then stones and beams that come down over each other, ever fewer.
Samples collapse(Random &random, int) {
	constexpr float kLong = 3.4f;
	Samples out(count_of(kLong));
	add_tone(out, 0.0f, 74.0f, 34.0f, 0.10f, 0.004f, 0.34f, 1.5f);
	add_burst(out, random, 0.0f, 620.0f, 180.0f, 0.6f, 0.004f, 0.11f, 1.3f);
	add_grains(out, random, 0.05f, 2.2f, [](float t) { return 95.0f * std::exp(-3.0f * t); }, 420.0f, 1.3f, 0.9f, 0.003f, 0.030f);
	add_grains(out, random, 0.15f, 2.9f, [](float t) { return 60.0f * std::exp(-3.2f * t); }, 1500.0f, 1.1f, 0.4f, 0.0008f, 0.008f);
	for (int i = 0; i < 6; ++i) { // the larger pieces
		const float at = random.between(0.12f, 1.5f), less = std::exp(-0.9f * at);
		add_tone(out, at, random.around(110.0f, 0.4f), random.around(56.0f, 0.2f), 0.03f, 0.002f, 0.08f, 0.7f * less);
		add_burst(out, random, at, random.around(900.0f, 0.5f), 320.0f, 0.8f, 0.001f, 0.020f, 0.7f * less);
	}
	clear_lows(out, 28.0f);
	set_loudness(out, 0.22f, 0.12f);
	fade_out(out, 0.7f);
	return out;
}

// Wood that breaks: a few sharp cracks close together and the splinters after them.
Samples timber(Random &random, int) {
	Samples out(count_of(0.9f));
	float at = 0.0f;
	for (int i = 0; i < 3; ++i) {
		const float less = 1.0f - 0.25f * float(i);
		add_burst(out, random, at, random.around(1500.0f, 0.3f), 900.0f, 1.3f, 0.0003f, 0.007f, 1.2f * less);
		add_ring(out, random, at, random.around(330.0f, 0.2f), 4, 0.022f, 0.45f, 0.65f);
		at += random.between(0.02f, 0.09f);
	}
	add_grains(out, random, 0.06f, 0.6f, [](float t) { return 70.0f * std::exp(-3.0f * t); }, 2200.0f, 0.8f, 0.3f, 0.0004f, 0.004f);
	clear_lows(out, 70.0f);
	set_loudness(out, 0.16f, 0.06f);
	fade_out(out, 0.2f);
	return out;
}

// A wire under power comes down: a snap, then it spits.
Samples zap(Random &random, int) {
	Samples out(count_of(1.1f));
	add_burst(out, random, 0.0f, 3600.0f, 2400.0f, 0.8f, 0.0002f, 0.012f, 1.3f);
	Filter band;
	band.set(2900.0f, 0.8f);
	Wander spit(random, 26.0f);
	for (std::size_t i = 0; i < out.size(); ++i) {
		const float t = float(i) / float(kRate);
		const float hum = std::sin(t * 100.0f * kTurn) > 0.0f ? 1.0f : 0.35f; // a hundred times a second
		const float on = smooth(0.55f, 0.75f, spit.next());
		out[i] += band.band(random.white()) * hum * on * 0.9f * std::exp(-3.0f * t);
	}
	clear_lows(out, 200.0f);
	set_loudness(out, 0.11f, 0.06f);
	fade_out(out, 0.2f);
	return out;
}

// A piece set in its place and knocked home.
Samples knock_home(Random &random, int) {
	Samples out(count_of(0.5f));
	add_tone(out, 0.0f, random.around(150.0f, 0.2f), 88.0f, 0.02f, 0.0015f, 0.05f, 0.9f);
	add_burst(out, random, 0.0f, random.around(900.0f, 0.4f), 500.0f, 1.0f, 0.0006f, 0.010f, 0.9f);
	add_ring(out, random, 0.0f, random.around(420.0f, 0.3f), 5, 0.030f, 0.35f, 0.6f);
	clear_lows(out, 60.0f);
	set_loudness(out, 0.11f, 0.04f);
	fade_out(out, 0.1f);
	return out;
}

} // namespace

void list_structures(std::vector<Sound> &out) {
	const Sound own[] = {
		{ "collapse", 3, false, collapse }, { "timber", 4, false, timber }, { "zap", 3, false, zap }, { "knock_home", 5, false, knock_home },
	};
	out.insert(out.end(), std::begin(own), std::end(own));
}

} // namespace unp::audio
