// Birds, frogs and insects: pure tones that glide, as their voices nearly are.

#include "core/audio/sounds.h"

namespace unp::audio {

namespace {

// One note: a tone that glides from `a` over `b` (halfway) to `c` Hz, with a trill of `depth` Hz
// `rate` times a second and a little of the octave above.
void add_note(Samples &out, float from, float seconds, float a, float b, float c, float loud, float depth = 0.0f, float rate = 0.0f, float octave = 0.12f) {
	const std::size_t first = count_of(from);
	const std::size_t length = count_of(seconds);
	float phase = 0.0f;
	for (std::size_t i = 0; i < length && first + i < out.size(); ++i) {
		const float x = float(i) / float(length);
		const float t = float(i) / float(kRate);
		const float hertz = mix(mix(a, b, x), mix(b, c, x), x) + (depth > 0.0f ? std::sin(t * rate * kTurn) * depth : 0.0f);
		const float shape = smooth(0.0f, 0.18f, x) * smooth(1.0f, 0.55f, x);
		out[first + i] += (std::sin(phase) + octave * std::sin(phase * 2.0f)) * shape * loud;
		phase = std::fmod(phase + kTurn * hertz / float(kRate), kTurn);
	}
}

void finish(Samples &out, float loudness, float window = 0.1f) {
	clear_lows(out, 80.0f);
	set_loudness(out, loudness, window);
	fade_out(out, 0.05f);
}

// Five kinds of songbird, two songs each.
Samples bird(Random &random, int variant) {
	Samples out(count_of(2.6f));
	const int kind = variant % 5;
	const float own = random.around(1.0f, 0.10f); // this one's own pitch
	float t = 0.02f;
	if (kind == 0) { // two notes, over and over
		const int times = 3 + int(random.share() * 3.0f);
		for (int i = 0; i < times; ++i) {
			add_note(out, t, 0.13f, 4300 * own, 4450 * own, 4200 * own, 1.0f);
			add_note(out, t + 0.17f, 0.17f, 3300 * own, 3250 * own, 3150 * own, 0.9f);
			t += 0.40f;
		}
	} else if (kind == 1) { // a run of quick falling notes that ends in a trill
		float gap = 0.17f;
		float pitch = 5200.0f * own;
		for (int i = 0; i < 11; ++i) {
			add_note(out, t, gap * 0.62f, pitch * 1.12f, pitch, pitch * 0.82f, 0.6f + 0.04f * i);
			t += gap;
			gap = std::max(gap * 0.88f, 0.062f);
			pitch *= 0.968f;
		}
		add_note(out, t, 0.42f, 3300 * own, 3900 * own, 3500 * own, 0.9f, 420.0f, 27.0f);
	} else if (kind == 2) { // slow, whistled, low
		const int notes = 3 + int(random.share() * 3.0f);
		for (int i = 0; i < notes; ++i) {
			const float pitch = random.around(2350.0f * own, 0.32f);
			const float seconds = random.between(0.14f, 0.32f);
			add_note(out, t, seconds, pitch * random.between(0.86f, 1.12f), pitch, pitch * random.between(0.84f, 1.16f), random.between(0.7f, 1.0f), 28.0f, 11.0f, 0.05f);
			t += seconds + random.between(0.03f, 0.12f);
		}
	} else if (kind == 3) { // short calls
		const int calls = 2 + int(random.share() * 4.0f);
		for (int i = 0; i < calls; ++i) {
			add_note(out, t, 0.055f, 3700 * own, 6200 * own, 4100 * own, 0.9f, 0.0f, 0.0f, 0.2f);
			t += random.between(0.13f, 0.34f);
		}
	} else { // a wren's chatter: notes tumbling over one another
		const float home = 4700.0f * own;
		while (t < 1.7f) {
			const float seconds = random.between(0.045f, 0.10f);
			add_note(out, t, seconds, random.around(home, 0.30f), random.around(home, 0.35f), random.around(home, 0.30f), random.between(0.5f, 1.0f));
			t += seconds + random.between(0.012f, 0.045f);
		}
	}
	finish(out, 0.11f);
	return out;
}

// Hoo, hoo-hoo.
Samples owl(Random &random, int) {
	Samples out(count_of(3.2f));
	const float pitch = random.around(345.0f, 0.08f);
	const float at[] = { 0.05f, 1.15f, 1.55f, 1.95f };
	const float length[] = { 0.62f, 0.24f, 0.24f, 0.75f };
	for (int i = 0; i < 4; ++i) {
		add_note(out, at[i], length[i], pitch * 0.94f, pitch * 1.03f, pitch * 0.90f, i == 0 || i == 3 ? 1.0f : 0.75f, 5.0f, 12.0f, 0.10f);
		add_burst(out, random, at[i], pitch * 1.1f, pitch, 3.0f, length[i] * 0.4f, length[i] * 0.16f, 0.12f); // breath
	}
	finish(out, 0.11f);
	return out;
}

// A gull: a voice rich in overtones that breaks upward and falls, several times.
Samples gull(Random &random, int) {
	Samples out(count_of(2.8f));
	const int calls = 2 + int(random.share() * 3.0f);
	const float own = random.around(940.0f, 0.12f);
	float t = 0.03f;
	Filter mouth;
	for (int c = 0; c < calls; ++c) {
		const float seconds = random.between(0.30f, 0.46f) * (c == 0 ? 1.25f : 1.0f);
		const std::size_t first = count_of(t), length = count_of(seconds);
		float phase = 0.0f;
		for (std::size_t i = 0; i < length && first + i < out.size(); ++i) {
			const float x = float(i) / float(length);
			const float hertz = own * (x < 0.22f ? mix(0.72f, 1.16f, smooth(0.0f, 0.22f, x)) : mix(1.16f, 0.80f, smooth(0.22f, 1.0f, x)));
			phase = std::fmod(phase + kTurn * hertz / float(kRate), kTurn * 8.0f);
			float voice = 0.0f;
			for (int k = 1; k <= 7; ++k) {
				voice += std::sin(phase * float(k)) / std::pow(float(k), 0.75f);
			}
			voice += random.white() * 0.18f;
			if (i % 32 == 0) {
				mouth.set(mix(1700.0f, 2700.0f, std::sin(x * 3.1416f)), 1.6f);
			}
			out[first + i] += mouth.band(voice) * smooth(0.0f, 0.10f, x) * smooth(1.0f, 0.5f, x);
		}
		t += seconds + random.between(0.05f, 0.16f);
	}
	finish(out, 0.11f);
	return out;
}

// A frog by the water: a string of pulses in a hollow throat.
Samples frog(Random &random, int variant) {
	Samples out(count_of(1.5f));
	const float own = random.around(variant % 2 ? 1250.0f : 620.0f, 0.12f);
	const int croaks = 1 + int(random.share() * 3.0f);
	float t = 0.02f;
	for (int c = 0; c < croaks; ++c) {
		const int pulses = 9 + int(random.share() * 7.0f);
		for (int i = 0; i < pulses; ++i) {
			const float x = float(i) / float(pulses);
			add_tone(out, t, own * mix(0.86f, 1.08f, x), own, 0.01f, 0.0015f, 0.0052f, 0.3f + std::sin(x * 3.1416f) * 0.7f);
			add_tone(out, t, own * 2.05f, own * 2.0f, 0.01f, 0.0012f, 0.0040f, 0.22f);
			t += random.between(0.0145f, 0.0165f);
		}
		t += random.between(0.13f, 0.22f);
	}
	finish(out, 0.11f);
	return out;
}

// Crickets: each its own pitch and beat, three pulses to a chirp. Whole beats: no seam.
Samples crickets(Random &random, int) {
	constexpr float kSeconds = 8.0f;
	Samples out(count_of(kSeconds));
	for (int c = 0; c < 4; ++c) {
		const float hertz = random.around(4350.0f, 0.13f);
		const int chirps = 13 + int(random.share() * 7.0f);
		const float every = kSeconds / float(chirps);
		const float loud = c == 0 ? 1.0f : random.between(0.2f, 0.6f);
		const float start = random.between(0.0f, every * 0.4f);
		for (int i = 0; i < chirps; ++i) {
			if (random.share() < 0.08f) {
				continue; // it rests a beat
			}
			for (int p = 0; p < 3; ++p) {
				add_note(out, start + every * float(i) + 0.021f * float(p), 0.017f, hertz, hertz * 1.005f, hertz * 0.985f, loud * (0.7f + 0.15f * float(p)), 0.0f, 0.0f, 0.06f);
			}
		}
	}
	set_loudness(out, 0.05f, 1.0f);
	return out;
}

} // namespace

void list_wildlife(std::vector<Sound> &out) {
	const Sound own[] = {
		{ "bird", 10, false, bird }, { "owl", 2, false, owl }, { "gull", 4, false, gull }, { "frog", 4, false, frog },
		{ "crickets", 1, true, crickets },
	};
	out.insert(out.end(), std::begin(own), std::end(own));
}

} // namespace unp::audio
